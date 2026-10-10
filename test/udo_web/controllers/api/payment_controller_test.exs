defmodule UdoWeb.Api.PaymentControllerTest do
  use UdoWeb.ConnCase, async: true

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]

  setup :verify_on_exit!

  @body %{
    "restaurantId" => "brand-1",
    "restaurantName" => "Store",
    "deliveryFee" => 5.0,
    "serviceFee" => 1.5,
    "tip" => 0,
    "items" => [%{"itemId" => "p1", "itemName" => "Milk", "price" => 3.49, "quantity" => 2}]
  }

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  defp held(cents), do: {:ok, %{id: "pi_app", status: "requires_payment_method", amount: cents, amount_received: 0,
                                client_secret: "pi_app_secret", created: 0, metadata: %{}}}

  test "the Idempotency-Key header reaches the processor, scoped to the caller", %{conn: conn} do
    user = user!()
    key = "intent:#{user.id}:3f1c2b9e-retry"
    expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [idempotency_key: ^key] -> held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn
             |> authed(user)
             |> put_req_header("idempotency-key", "3f1c2b9e-retry")
             |> post(~p"/api/v1/payments/intents", @body)
             |> json_response(200)
  end

  test "old builds without the header work as before", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [] -> held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(200)
  end

  test "an old build that showed lower fees than the server's: 426, asked to update, no hold", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
    body = Map.merge(@body, %{"deliveryFee" => 2.0, "serviceFee" => 1.0})

    assert %{"error" => "update_app", "message" => message} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", body) |> json_response(426)

    assert message =~ "update U-DO"
  end

  test "an order for another address than the hold: 409 with a message the app shows as is", %{conn: conn} do
    assert UdoWeb.Api.PaymentErrors.handles?(:address_changed)

    assert %{"error" => "address_changed", "message" => message} =
             conn |> UdoWeb.Api.PaymentErrors.render(:address_changed) |> json_response(409)

    assert message =~ "Your card wasn't charged"
  end

  describe "with a saved cart (cartId)" do
    setup do
      user = user!()
      store = Udo.CatalogFixtures.store!()
      milk = Udo.CatalogFixtures.product!(store, "Milk", "3.49")
      {:ok, line} = Udo.Carts.add_item(user.id, store.id, %{product_id: milk.product.id, name: "Milk", description: "", price: "3.49"})
      body = Map.merge(@body, %{"restaurantId" => store.id, "serverPricing" => true, "cartId" => line.cart_id, "cartItemIds" => [line.id]})
      {:ok, user: user, milk: milk, body: body}
    end

    test "a line the store stopped selling: 409 with the names, no hold", %{conn: conn, user: user, milk: milk, body: body} do
      Udo.Repo.update!(Ecto.Changeset.change(milk.shelf, is_available: false))

      assert %{"error" => "items_unavailable", "message" => message, "items" => [%{"name" => "Milk", "cartItemId" => _}]} =
               conn |> authed(user) |> post(~p"/api/v1/payments/intents", body) |> json_response(409)

      assert message =~ "no longer available: Milk"
    end

    test "someone else's cart: 404, no hold", %{conn: conn, body: body} do
      assert %{"error" => "cart_not_found"} =
               conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", body) |> json_response(404)
    end

    test "the hold is the server's total for the cart, whatever the app sent", %{conn: conn, user: user, body: body} do
      test_pid = self()

      expect(Udo.PaymentsMock, :create_intent, fn cents, meta, [] ->
        send(test_pid, {:meta, meta})
        held(cents)
      end)

      body = put_in(body["items"], [%{"itemId" => "x", "itemName" => "Milk", "price" => 0.01, "quantity" => 1}])
      # 3.49 + 0.28 tax + 5.00 + 1.50 (server fees)
      assert %{"total" => "10.27"} = conn |> authed(user) |> post(~p"/api/v1/payments/intents", body) |> json_response(200)
      assert_received {:meta, %{"cart_sig" => _}}
    end
  end

  test "config gives the apps the server's publishable key", %{conn: conn} do
    assert %{"publishableKey" => "pk_test_fake"} =
             conn |> authed(user!()) |> get(~p"/api/v1/payments/config") |> json_response(200)
  end

  describe "saved card" do
    defp card(pm), do: {:ok, %{id: pm, brand: "visa", last4: "4242", exp_month: 12, exp_year: 2034}}

    test "attach makes a customer once, saves the card, and GET returns it", %{conn: conn} do
      user = user!()
      expect(Udo.PaymentsMock, :create_customer, fn %{"user_id" => _}, "customer:" <> _ -> {:ok, %{id: "cus_1"}} end)
      expect(Udo.PaymentsMock, :attach_card, fn "pm_1", "cus_1" -> card("pm_1") end)

      assert %{"id" => "pm_1", "brand" => "visa", "last4" => "4242", "expMonth" => 12, "expYear" => 2034} =
               conn |> authed(user) |> post(~p"/api/v1/stripe/attach-payment-method", %{paymentMethodId: "pm_1"}) |> json_response(200)

      assert %{"hasPaymentMethod" => true, "paymentMethod" => %{"id" => "pm_1", "last4" => "4242"}} =
               build_conn() |> authed(user) |> get(~p"/api/v1/stripe/payment-method") |> json_response(200)

      # A second card reuses the customer and detaches the old one.
      expect(Udo.PaymentsMock, :attach_card, fn "pm_2", "cus_1" -> card("pm_2") end)
      expect(Udo.PaymentsMock, :detach_card, fn "pm_1" -> card("pm_1") end)

      assert %{"id" => "pm_2"} =
               build_conn() |> authed(user) |> post(~p"/api/v1/stripe/attach-payment-method", %{paymentMethodId: "pm_2"}) |> json_response(200)
    end

    test "a customer from another Stripe account is replaced once", %{conn: conn} do
      user = user!()
      Udo.Repo.insert!(%Udo.Accounts.Profile{id: user.id, stripe_customer_id: "cus_old"})
      expect(Udo.PaymentsMock, :attach_card, fn "pm_1", "cus_old" -> {:error, :not_found} end)
      expect(Udo.PaymentsMock, :create_customer, fn _meta, _key -> {:ok, %{id: "cus_new"}} end)
      expect(Udo.PaymentsMock, :attach_card, fn "pm_1", "cus_new" -> card("pm_1") end)

      assert %{"id" => "pm_1"} =
               conn |> authed(user) |> post(~p"/api/v1/stripe/attach-payment-method", %{paymentMethodId: "pm_1"}) |> json_response(200)

      assert Udo.Repo.get!(Udo.Accounts.Profile, user.id).stripe_customer_id == "cus_new"
    end

    test "a bad or missing card id is a 422 with a message the app shows", %{conn: conn} do
      user = user!()
      expect(Udo.PaymentsMock, :create_customer, fn _meta, _key -> {:ok, %{id: "cus_1"}} end)
      expect(Udo.PaymentsMock, :attach_card, fn "pm_bad", "cus_1" -> {:error, :not_found} end)

      assert %{"error" => _} =
               conn |> authed(user) |> post(~p"/api/v1/stripe/attach-payment-method", %{paymentMethodId: "pm_bad"}) |> json_response(422)

      assert %{"error" => _} =
               build_conn() |> authed(user) |> post(~p"/api/v1/stripe/attach-payment-method", %{}) |> json_response(422)

      assert %{"hasPaymentMethod" => false} =
               build_conn() |> authed(user) |> get(~p"/api/v1/stripe/payment-method") |> json_response(200)
    end

    test "delete detaches and forgets the card; a card Stripe lost still deletes", %{conn: conn} do
      user = user!()
      saved = %{"id" => "pm_1", "brand" => "visa", "last4" => "4242", "expMonth" => 12, "expYear" => 2034}
      Udo.Repo.insert!(%Udo.Accounts.Profile{id: user.id, stripe_customer_id: "cus_1", saved_payment_method: saved})
      expect(Udo.PaymentsMock, :detach_card, fn "pm_1" -> {:error, :not_found} end)

      assert %{"deleted" => true} = conn |> authed(user) |> delete(~p"/api/v1/stripe/payment-method") |> json_response(200)
      assert Udo.Payments.saved_card(user.id) == nil

      # Nothing saved: still fine, no Stripe call.
      assert %{"deleted" => true} = build_conn() |> authed(user) |> delete(~p"/api/v1/stripe/payment-method") |> json_response(200)
    end
  end
end
