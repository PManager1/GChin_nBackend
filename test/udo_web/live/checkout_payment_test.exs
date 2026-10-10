defmodule UdoWeb.CheckoutPaymentTest do
  use UdoWeb.ConnCase, async: true

  import Mox
  import Phoenix.LiveViewTest
  import Udo.ZoneFixtures, only: [dc_polygon!: 0, stub_google: 0, legacy_address!: 2]

  alias Udo.Orders.Order
  alias Udo.Repo

  setup :verify_on_exit!

  # Carts are priced from the store's catalog: store "brand-1" sells Milk (1 gal) at $3.49.
  defp milk_id do
    store = Udo.CatalogFixtures.store!(%{id: "brand-1", name: "Store"})
    Udo.CatalogFixtures.product!(store, "Milk", "3.49", description: "1 gal").product.id
  end

  setup %{conn: conn} do
    dc_polygon!()
    stub_google()
    user = Udo.ChatFixtures.user!()
    legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

    {:ok, _} =
      Udo.Carts.add_item(user.id, "brand-1", %{brand_name: "Store", product_id: milk_id(), name: "Milk", description: "1 gal", price: "3.49"})

    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, conn: init_test_session(conn, %{"user_token" => token}), user: user}
  end

  defp held(id, cents, user, meta \\ %{}) do
    %{id: id, status: "requires_capture", amount: cents, amount_received: 0, client_secret: id <> "_secret",
      created: System.os_time(:second), metadata: Map.merge(meta, %{"app" => "udo", "user_id" => user.id})}
  end

  test "hold the card, confirm it, and the order is placed once", %{conn: conn, user: user} do
    test_pid = self()

    expect(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold, cents, meta})
      {:ok, %{held("pi_web", cents, user, meta) | status: "requires_payment_method"}}
    end)

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")

    html = render_click(view, "start_payment")
    assert_received {:hold, cents, meta}
    assert html =~ "We&#39;ll hold up to"
    assert html =~ ~s(data-client-secret="pi_web_secret")
    assert meta["app"] == "udo"
    assert meta["tip"]

    # The card was confirmed in Stripe's frame; the hook reports back.
    expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_web" -> {:ok, held("pi_web", cents, user, meta)} end)
    assert render_hook(view, "payment_confirmed", %{"payment_intent_id" => "pi_web"}) =~ "Order placed successfully"

    assert Udo.Carts.get_cart(user.id, "brand-1").items == []

    order = Repo.get_by!(Order, payment_intent_id: "pi_web")
    assert order.payment_status == "authorized"
    assert order.authorized_cents == cents
    assert Udo.Payments.hold_cents(order.total_amount) == cents
  end

  test "cart drawer, checkout page, card hold and order agree on one total", %{conn: conn, user: user} do
    test_pid = self()
    # The cart summary is what the drawer and the apps show (tip not included).
    summary = Udo.Carts.calculate_summary(Udo.Carts.get_cart(user.id, "brand-1"))
    # 3.49 + 5.00 + 1.50 + 0.28 tax
    assert Decimal.equal?(summary.total, "10.27")

    expect(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold, cents, meta})
      {:ok, %{held("pi_sum", cents, user, meta) | status: "requires_payment_method"}}
    end)

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    html = render_click(view, "update_tip", %{"tip" => "0"})
    assert html =~ "10.27"

    render_click(view, "start_payment")
    assert_received {:hold, cents, meta}
    assert cents == Udo.Payments.hold_cents(summary.total)

    expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_sum" -> {:ok, held("pi_sum", cents, user, meta)} end)
    render_hook(view, "payment_confirmed", %{"payment_intent_id" => "pi_sum"})

    order = Repo.get_by!(Order, payment_intent_id: "pi_sum")
    assert Decimal.equal?(order.total_amount, summary.total)
    assert Decimal.equal?(order.delivery_fee, summary.delivery_fee)
    assert Decimal.equal?(order.service_fee, summary.service_fee)
    assert Decimal.equal?(order.tax, summary.tax)
  end

  test "switching to pickup and back keeps the server's delivery fee", %{conn: conn, user: user} do
    test_pid = self()

    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold, cents, meta})
      {:ok, held("pi_mode", cents, user, meta)}
    end)

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    render_click(view, "update_tip", %{"tip" => "0"})
    # Pickup: no delivery fee. 3.49 + 1.50 + 0.28
    assert render_click(view, "toggle_delivery_mode") =~ "5.27"
    # Back to delivery: the same $5.00 as before, not an old hard-coded value.
    assert render_click(view, "toggle_delivery_mode") =~ "10.27"

    render_click(view, "toggle_delivery_mode")
    render_click(view, "start_payment")
    assert_received {:hold, cents, meta}
    assert cents == Udo.Payments.hold_cents("5.27")
    assert meta["mode"] == "pickup"
  end

  test "picking a farther address at checkout reprices grocery delivery right away and drops the started payment", %{conn: conn, user: user} do
    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts -> {:ok, held("pi_web", cents, user, meta)} end)
    {:ok, _} = Udo.Payments.Checkout.update_pricing(%{"delivery_per_mile_cents" => "1.00"})

    # Store branch and the default address on the same spot: 0 miles.
    Repo.update_all(Udo.Brands.BrandLocation, set: [latitude: 38.9, longitude: -77.03])
    Repo.update_all(Udo.Address, set: [latitude: 38.9, longitude: -77.03])

    far =
      Repo.insert!(%Udo.Address{user_id: user.id, display: "Far St, Washington, DC", address_type: "house", is_default: false,
                                latitude: 38.80, longitude: -76.92})

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    assert :sys.get_state(view.pid).socket.assigns.delivery_fee == 5.0

    render_click(view, "start_payment")
    assert :sys.get_state(view.pid).socket.assigns.payment

    send(view.pid, {:address_selected, %{id: far.id, display: far.display}})
    assert render(view) =~ "Far St"

    # Road miles (the Google stub: straight line × 1.25).
    miles = Udo.ZoneFixtures.road_miles({38.9, -77.03}, {38.80, -76.92})
    assigns = :sys.get_state(view.pid).socket.assigns
    assert assigns.delivery_fee == (500 + round(100 * miles)) / 100
    assert assigns.delivery_fee > 5.0
    assert assigns.address_id == far.id
    assert assigns.payment == nil

    # The new hold uses the miles the page showed: no second Google call.
    flush_routes()
    test_pid = self()
    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold_meta, meta})
      {:ok, held("pi_far", cents, user, meta)}
    end)

    render_click(view, "start_payment")
    assert_received {:hold_meta, %{"miles" => held_miles}}
    assert_in_delta String.to_float(held_miles), miles, 1.0e-9
    refute_received {:google_called, "routes", _}
  end

  defp flush_routes do
    receive do
      {:google_called, "routes", _} -> flush_routes()
    after
      0 -> :ok
    end
  end

  test "a line the store stopped selling blocks checkout until one tap removes it", %{conn: conn, user: user} do
    Udo.Repo.update_all(Udo.Brands.BrandProduct, set: [is_available: false])

    {:ok, view, html} = live(conn, ~p"/checkout?brand_id=brand-1")
    assert html =~ "No longer available: Milk"
    assert has_element?(view, ~s(button[phx-click="start_payment"][disabled]))

    html = render_click(view, "remove_unavailable")
    refute html =~ "No longer available"
    assert Udo.Carts.get_cart(user.id, "brand-1").items == []
  end

  test "a declined card shows Stripe's message and places nothing", %{conn: conn, user: user} do
    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts -> {:ok, held("pi_web", cents, user, meta)} end)
    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    render_click(view, "start_payment")

    assert render_hook(view, "payment_failed", %{"message" => "Your card was declined."}) =~ "Your card was declined."
    assert Repo.aggregate(Order, :count) == 0
  end

  test "changing the tip discards a started payment", %{conn: conn, user: user} do
    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts -> {:ok, held("pi_web", cents, user, meta)} end)
    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    assert render_click(view, "start_payment") =~ "Pay &amp; place order"

    html = render_click(view, "update_tip", %{"tip" => "20"})
    assert html =~ "Continue to payment"
    refute html =~ "data-client-secret"
  end

  test "the bank-redirect return page finishes the order once", %{conn: conn, user: user} do
    test_pid = self()

    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold, cents, meta})
      {:ok, held("pi_redirect", cents, user, meta)}
    end)

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    render_click(view, "start_payment")
    assert_received {:hold, cents, meta}

    stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_redirect" -> {:ok, held("pi_redirect", cents, user, meta)} end)

    {:ok, _view, html} = live(conn, ~p"/checkout/complete?payment_intent=pi_redirect")
    assert html =~ "Order placed successfully"
    assert Udo.Carts.get_cart(user.id, "brand-1").items == []

    # A reload finds the order even though the cart it came from is empty now.
    {:ok, _view, html} = live(conn, ~p"/checkout/complete?payment_intent=pi_redirect")
    assert html =~ "Order placed successfully"
    assert Repo.aggregate(Order, :count) == 1
  end

  test "the return page leaves a line added after the bank redirect began", %{conn: conn, user: user} do
    test_pid = self()

    stub(Udo.PaymentsMock, :create_intent, fn cents, meta, _opts ->
      send(test_pid, {:hold, cents, meta})
      {:ok, held("pi_redirect", cents, user, meta)}
    end)

    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    render_click(view, "start_payment")
    assert_received {:hold, cents, meta}

    # The return page rebuilds from the cart, so a line added meanwhile changes the
    # price: that order is refused and the whole cart stays.
    bread = Udo.CatalogFixtures.product!(%Udo.Brands.Brand{id: "brand-1"}, "Bread", "2.50")
    {:ok, _} = Udo.Carts.add_item(user.id, "brand-1", %{product_id: bread.product.id, name: "Bread", description: "", price: "2.50"})
    stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_redirect" -> {:ok, held("pi_redirect", cents, user, meta)} end)
    stub(Udo.PaymentsMock, :cancel_intent, fn "pi_redirect", _key -> {:ok, %{held("pi_redirect", cents, user, meta) | status: "canceled"}} end)

    # The cart no longer matches what was held: a clear message and a way back, not an error page.
    {:ok, _view, html} = live(conn, ~p"/checkout/complete?payment_intent=pi_redirect")
    assert html =~ "Your cart changed"
    assert html =~ "Your card wasn&#39;t charged"
    assert html =~ ~s(href="/checkout?brand_id=brand-1")
    assert Udo.Carts.get_cart(user.id, "brand-1").items |> Enum.map(& &1.name) |> Enum.sort() == ["Bread", "Milk"]
    assert Repo.aggregate(Order, :count) == 0
  end

  test "cart drawer shows the driver tip and a total that includes it", %{user: user} do
    html =
      render_component(UdoWeb.CartComponent,
        id: "cart", open: true, current_user_id: user.id, active_brand_id: "brand-1")

    assert html =~ "Driver tip"
    assert html =~ "Store · 650 W Baltimore St"
    # 15% of 3.49 = 0.52; 10.27 + 0.52
    assert html =~ "$0.52"
    assert html =~ "$10.79"
    assert html =~ "tip=15"
  end

  test "checkout starts with the tip picked in the cart drawer", %{conn: conn} do
    # 20% of 3.49 = 0.70; 10.27 + 0.70
    {:ok, _view, html} = live(conn, ~p"/checkout?brand_id=brand-1&tip=20")
    assert html =~ "10.97"

    # Unknown values fall back to 15%: 10.27 + 0.52
    {:ok, _view, html} = live(conn, ~p"/checkout?brand_id=brand-1&tip=99")
    assert html =~ "10.79"
  end

  test "cart drawer: Custom tip shows an amount box, and the total and checkout link use it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")
    refute has_element?(view, "#cart-custom-tip")

    view |> element(~s(#cart-drawer button[phx-value-pct="custom"])) |> render_click()
    assert has_element?(view, "#cart-custom-tip-input")

    html = view |> form("#cart-custom-tip", %{amount: "7.50"}) |> render_change()
    # 10.27 + 7.50
    assert html =~ "$17.77"
    assert html =~ "tip_amount=7.50"

    # A minus amount is ignored: the tip stays $7.50.
    assert view |> form("#cart-custom-tip", %{amount: "-3"}) |> render_change() =~ "$17.77"
  end

  test "checkout starts with the custom tip typed in the cart drawer", %{conn: conn} do
    # 10.27 + 7.50
    {:ok, _view, html} = live(conn, ~p"/checkout?brand_id=brand-1&tip=custom&tip_amount=7.50")
    assert html =~ "17.77"
  end
end
