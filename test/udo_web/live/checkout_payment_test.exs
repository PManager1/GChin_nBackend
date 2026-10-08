defmodule UdoWeb.CheckoutPaymentTest do
  use UdoWeb.ConnCase, async: true

  import Mox
  import Phoenix.LiveViewTest
  import Udo.ZoneFixtures, only: [dc_polygon!: 0, stub_google: 0, legacy_address!: 2]

  alias Udo.Orders.Order
  alias Udo.Repo

  setup :verify_on_exit!

  setup %{conn: conn} do
    dc_polygon!()
    stub_google()
    user = Udo.ChatFixtures.user!()
    legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

    {:ok, _} =
      Udo.Carts.add_item(user.id, "brand-1", %{brand_name: "Store", name: "Milk", description: "1 gal", price: "3.49"})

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
    {:ok, _} = Udo.Carts.add_item(user.id, "brand-1", %{name: "Bread", description: "", price: "2.50"})
    stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_redirect" -> {:ok, held("pi_redirect", cents, user, meta)} end)
    stub(Udo.PaymentsMock, :cancel_intent, fn "pi_redirect", _key -> {:ok, %{held("pi_redirect", cents, user, meta) | status: "canceled"}} end)

    {:ok, _view, html} = live(conn, ~p"/checkout/complete?payment_intent=pi_redirect")
    assert html =~ "couldn&#39;t place this order"
    assert Udo.Carts.get_cart(user.id, "brand-1").items |> Enum.map(& &1.name) |> Enum.sort() == ["Bread", "Milk"]
    assert Repo.aggregate(Order, :count) == 0
  end
end
