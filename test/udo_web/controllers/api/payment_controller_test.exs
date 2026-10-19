defmodule UdoWeb.Api.PaymentControllerTest do
  use UdoWeb.ConnCase, async: true

  import Mox

  setup :verify_on_exit!

  # Tax comes from Stripe at the customer's address, so every shopper here has one.
  defp user! do
    user = Udo.ChatFixtures.user!()
    Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
    user
  end

  @body %{
    "restaurantId" => "brand-1",
    "restaurantName" => "Store",
    "deliveryFee" => 5.0,
    "serviceFee" => 1.5,
    "tip" => 0,
    "items" => [%{"itemId" => "p1", "itemName" => "Milk", "price" => 3.49, "quantity" => 2}],
    # The tax this build showed (the test Stripe's answer for 6.98 of milk, from POST /payments/quote).
    "shownTaxCents" => 56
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

  test "builds without the header work as before", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [] -> held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(200)
  end

  test "an old build that showed lower fees than the server's: 426, asked to update, no hold", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
    body = Map.merge(@body, %{"deliveryFee" => 2.0, "serviceFee" => 1.0})

    assert %{"error" => "update_app", "message" => message} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", body) |> json_response(426)

    assert message =~ "update BigShift"
  end

  test "strict tax check on: a build that didn't show Stripe's tax (it worked tax out on the phone): 426, asked to update, no hold", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
    user = user!()
    :ok = Udo.SiteVariables.put_switch("tax_check_strict", true, user.id)

    assert %{"error" => "update_app"} =
             conn |> authed(user) |> post(~p"/api/v1/payments/intents", Map.delete(@body, "shownTaxCents")) |> json_response(426)
  end

  test "strict tax check off (until the new apps are out): that build still checks out, held with Stripe's tax", %{conn: conn} do
    test = self()
    expect(Udo.PaymentsMock, :create_intent, fn cents, meta, _ -> send(test, {:meta, meta}); held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", Map.delete(@body, "shownTaxCents")) |> json_response(200)

    assert_received {:meta, %{"tax_source" => "stripe", "tax_cents" => "56"}}
  end

  test "a build that showed another tax: 409 price_changed with the new numbers, no hold", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)

    assert %{"error" => "price_changed", "message" => message, "tax" => "0.56", "taxCents" => 56, "total" => "14.04", "taxQuote" => quote} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", Map.put(@body, "shownTaxCents", 80)) |> json_response(409)

    assert message =~ "Tax was updated"
    assert is_binary(quote)
  end

  describe "POST /payments/quote" do
    test "the server's price with Stripe's tax; the hold sends it back and reuses that calculation", %{conn: conn} do
      user = user!()
      expect(Udo.PaymentsMock, :calculate_tax, 1, &Udo.DataCase.fake_stripe_tax/2)

      assert %{"subtotal" => "6.98", "deliveryFee" => "5.00", "serviceFee" => "1.50", "tax" => "0.56", "taxCents" => 56,
               "total" => "14.04", "taxQuote" => quote} =
               conn |> authed(user) |> post(~p"/api/v1/payments/quote", Map.delete(@body, "shownTaxCents")) |> json_response(200)

      # The hold with that quote: no second Stripe Tax call, even from another server (this one's
      # cache is cleared for this customer): the quote's answer is signed by the server.
      :ets.match_delete(:udo_tax_cache, {{user.id, :_}, :_, :_})
      expect(Udo.PaymentsMock, :create_intent, fn cents, %{"tax_cents" => "56"}, [] -> held(cents) end)

      assert %{"total" => "14.04"} =
               build_conn() |> authed(user) |> post(~p"/api/v1/payments/intents", Map.merge(@body, %{"taxQuote" => quote}))
               |> json_response(200)
    end

    test "a quote for another basket isn't reused", %{conn: conn} do
      user = user!()
      %{"taxQuote" => quote} = conn |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(200)
      :ets.match_delete(:udo_tax_cache, {{user.id, :_}, :_, :_})

      # Another basket: Stripe is asked again (and the shown tax no longer matches).
      expect(Udo.PaymentsMock, :calculate_tax, 1, &Udo.DataCase.fake_stripe_tax/2)
      other = Map.merge(@body, %{"taxQuote" => quote, "items" => [%{"itemId" => "p1", "itemName" => "Milk", "price" => 3.49, "quantity" => 3}]})
      assert %{"error" => "price_changed"} = build_conn() |> authed(user) |> post(~p"/api/v1/payments/intents", other) |> json_response(409)
    end

    test "Stripe down: 503; an address Stripe can't place: 422; paused: the apps' service_paused sheet (422)", %{conn: conn} do
      user = user!()
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, {:network, :timeout}} end)
      assert %{"error" => "tax_unavailable"} = conn |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(503)

      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, :bad_address} end)
      assert %{"error" => "bad_address"} = build_conn() |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(422)

      :ok = Udo.SiteVariables.put_switch("checkout_paused", true, user.id)
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no Stripe call while paused") end)
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold while paused") end)
      assert %{"error" => "service_paused"} = build_conn() |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(422)
      assert %{"error" => "service_paused"} = build_conn() |> authed(user) |> post(~p"/api/v1/payments/intents", @body) |> json_response(422)
    end

    test "20 Stripe calls an hour per customer: then 429 and no Stripe call", %{conn: conn} do
      user = user!()
      for _ <- 1..20, do: assert(Udo.Payments.Tax.allow_call({:quote, user.id}) == :ok)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("over the limit: no Stripe call") end)
      assert %{"error" => "too_many_tax_checks", "message" => "Please wait a few minutes and try again."} =
               conn |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(429)
    end

    test "quotes over the hourly cap are refused, but a paying customer's hold still goes through", %{conn: conn} do
      hour = "tax_limit:" <> String.slice(DateTime.to_iso8601(DateTime.utc_now()), 0, 13)
      Udo.Repo.query!("INSERT INTO metadata (id, type, data, inserted_at, updated_at) VALUES ($1, 'tax_limit', $2, now(), now())",
        [hour, %{"quotes" => 800}])

      user = user!()

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert %{"error" => "tax_unavailable"} = conn |> authed(user) |> post(~p"/api/v1/payments/quote", @body) |> json_response(503)
        end)

      assert log =~ "more than 800 tax quotes this hour"

      expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [] -> held(cents) end)
      assert %{"paymentIntentId" => "pi_app"} = build_conn() |> authed(user) |> post(~p"/api/v1/payments/intents", @body) |> json_response(200)
    end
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
      # One milk from the catalog: Stripe's tax (the test fake) is 0.28.
      body = Map.merge(@body, %{"restaurantId" => store.id, "serverPricing" => true, "cartId" => line.cart_id, "cartItemIds" => [line.id],
                                "shownTaxCents" => 28})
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

  describe "no tax from Stripe, no hold" do
    test "Stripe down: 503 tax_unavailable with the message the apps show, and no hold", %{conn: conn} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)

      assert %{"error" => "tax_unavailable", "message" => "We can't calculate tax right now. Please try again in a minute."} =
               conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(503)

      assert Udo.Repo.aggregate(Udo.Orders.Order, :count) == 0
    end

    test "Stripe can't place the address: 422 bad_address; no address with a ZIP: 422 no_address", %{conn: conn} do
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, :bad_address} end)

      assert %{"error" => "bad_address"} =
               conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(422)

      assert %{"error" => "no_address"} =
               build_conn() |> authed(Udo.ChatFixtures.user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(422)
    end

    test "placing an order for a hold with no Stripe tax on it: 409 checkout_again (not a 5xx the apps retry), no order",
         %{conn: conn} do
      user = user!()
      held = %{id: "pi_app", status: "requires_capture", amount: 1404, amount_received: 0, client_secret: "s", created: 0,
               metadata: %{"user_id" => user.id}}

      stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_app" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_app", _ -> {:ok, %{held | status: "canceled"}} end)

      body = Map.put(@body, "paymentIntentId", "pi_app")

      assert %{"error" => "checkout_again"} =
               conn |> authed(user) |> post(~p"/api/v1/orders", body) |> json_response(409)

      assert Udo.Repo.aggregate(Udo.Orders.Order, :count) == 0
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
