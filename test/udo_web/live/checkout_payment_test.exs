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

  describe "login and phone step before payment" do
    test "a guest is asked to log in and can't start a payment", %{conn: conn} do
      {:ok, view, html} = live(Phoenix.ConnTest.build_conn(), ~p"/checkout?brand_id=brand-1")
      _ = conn
      assert html =~ "Log in to check out"
      assert has_element?(view, "button[phx-click=start_payment][disabled]")
    end

    test "a Google user without a phone adds one with a code, then can pay" do
      user = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate()})
      leftover = Ecto.UUID.generate()
      test = self()

      Req.Test.stub(Udo.Auth.SupabaseClient, fn conn ->
        send(test, {:supabase, conn.method, conn.request_path})

        body =
          case conn.request_path do
            "/auth/v1/verify" -> %{"access_token" => "at", "refresh_token" => "rt", "user" => %{"id" => leftover, "phone" => "12025550199"}}
            _ -> %{}
          end

        Req.Test.json(conn, body)
      end)

      conn = init_test_session(Phoenix.ConnTest.build_conn(), %{"user_token" => Udo.Accounts.generate_user_session_token(user)})
      {:ok, view, html} = live(conn, ~p"/checkout?brand_id=brand-1")

      assert html =~ "Your phone number"
      assert has_element?(view, "button[phx-click=start_payment][disabled]")

      view |> form("form[phx-submit=phone_send]", %{phone: "202-555-0199"}) |> render_submit()
      html = view |> form("form[phx-submit=phone_verify]", %{code: "123456"}) |> render_submit()

      refute html =~ "Your phone number"
      refute has_element?(view, "button[phx-click=start_payment][disabled]")
      assert Repo.get!(Udo.Accounts.User, user.id).phone == "+12025550199"
      assert_received {:supabase, "DELETE", "/auth/v1/admin/users/" <> ^leftover}
    end

    # The phone belongs to account A; this Google account B already has an address, so
    # both are kept and the page offers "Continue with that account".
    defp kept_both_checkout do
      phone = "+1202555#{1000 + System.unique_integer([:positive]) |> rem(9000)}"
      a = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: phone})
      b = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate()})
      Repo.insert!(%Udo.Address{user_id: b.id, display: "1 Main St", address_type: "home"})

      Req.Test.stub(Udo.Auth.SupabaseClient, fn conn ->
        body =
          if conn.request_path == "/auth/v1/verify",
            do: %{"access_token" => "at", "refresh_token" => "rt", "user" => %{"id" => a.id, "phone" => String.trim_leading(phone, "+")}},
            else: %{}

        Req.Test.json(conn, body)
      end)

      conn = init_test_session(Phoenix.ConnTest.build_conn(), %{"user_token" => Udo.Accounts.generate_user_session_token(b)})
      {:ok, view, _html} = live(conn, ~p"/checkout?brand_id=brand-1")

      view |> form("form[phx-submit=phone_send]", %{phone: phone}) |> render_submit()
      view |> form("form[phx-submit=phone_verify]", %{code: "123456"}) |> render_submit()
      html = render_click(view, "use_other_account")
      assert html =~ "Your other account has data"

      {view, a}
    end

    defp switch_token(view) do
      [_, tag] = Regex.run(~r/<input([^>]*name="login_token"[^>]*)>/, render(view))

      case Regex.run(~r/value="([^"]*)"/, tag) do
        [_, token] -> token
        nil -> ""
      end
    end

    test "kept both: the login token is made on tap, for the account the server holds" do
      {view, a} = kept_both_checkout()
      assert switch_token(view) == ""

      # Whatever the browser sends is ignored.
      render_click(view, "switch_account", %{"id" => Ecto.UUID.generate()})

      assert {:ok, %{id: id}} = Udo.Auth.exchange_login_token(switch_token(view))
      assert id == a.id
    end

    test "kept both: after 10 minutes the tap no longer switches" do
      {view, _a} = kept_both_checkout()

      :sys.replace_state(view.pid, fn %{socket: socket} = state ->
        past = DateTime.add(DateTime.utc_now(), -1, :second)
        %{state | socket: Phoenix.Component.assign(socket, :other_account, %{socket.assigns.other_account | until: past})}
      end)

      html = render_click(view, "switch_account")
      assert html =~ "That took too long"
      assert switch_token(view) == ""
    end
  end

  test "the sign-in buttons: Apple and Google, linking to the browser flow" do
    html = render_component(&UdoWeb.SigninModal.social_buttons/1, %{})
    assert html =~ "Continue with Apple"
    assert html =~ ~s(href="/auth/oauth/google")
    assert html =~ ~s(data-last-used="google")
  end
end
