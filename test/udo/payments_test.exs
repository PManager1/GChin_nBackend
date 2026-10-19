defmodule Udo.PaymentsTest do
  use Udo.DataCase, async: true

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{Payments, Picking, Repo}
  alias Udo.Orders.Order
  alias Udo.Payments.{Checkout, Guard, Webhook}
  alias Udo.Picking.Sweeper

  setup :verify_on_exit!

  defp intent(attrs) do
    intent =
      Map.merge(
        %{id: "pi_1", status: "requires_capture", amount: 0, amount_received: 0, client_secret: "pi_1_secret",
          created: System.os_time(:second), metadata: %{}},
        attrs
      )

    # Every hold carries Stripe's tax (Checkout.start/4): 2 × Milk at 3.49 → 0.56 from the fake Stripe.
    %{intent | metadata: Map.merge(held_tax_meta(56), intent.metadata)}
  end

  # An order holding `cents` on intent `id` (the fixture total is 13.16).
  defp paid_order!(customer, id \\ "pi_1", status \\ "authorized") do
    order!(customer)
    |> Order.pick_changeset(%{payment_status: status})
    |> Ecto.Changeset.change(payment_intent_id: id, authorized_cents: Payments.hold_cents("13.16"))
    |> Repo.update!()
  end

  describe "hold amount" do
    test "total × 1.15, rounded up to the cent, the same everywhere" do
      assert Payments.hold_cents("34.49") == 3967
      assert Payments.hold_cents("10.00") == 1150
      # 0.01 × 1.15 = 0.0115 → rounds up to 2¢; never below the total
      assert Payments.hold_cents("0.01") == 2
      assert Payments.hold_cents(Decimal.new("13.16")) == Payments.hold_cents(13.16)
      assert Payments.cents("13.16") == 1316
    end

    test "every hold carries app metadata the orphan search looks for" do
      meta = Payments.metadata("user-1", "brand-1", nil)
      assert meta["app"] == "udo"
      assert Payments.held_intents_query() =~ ~s(metadata["app"]:"#{meta["app"]}")
      assert Payments.held_intents_query() =~ ~s(status:"requires_capture")
    end
  end

  describe "fees" do
    test "one placeholder rule: $5.00 delivery, $1.50 service, and no tax (tax only comes from Stripe)" do
      f = Checkout.fees(Decimal.new("57.94"), item_count: 3)
      assert Decimal.equal?(f.delivery_fee, "5.00")
      assert Decimal.equal?(f.service_fee, "1.50")
      refute Map.has_key?(f, :tax)
    end

    test "pickup has no delivery fee; an empty cart has no fees; the address is ignored for now" do
      assert Decimal.equal?(Checkout.fees("10.00", item_count: 1, mode: "pickup").delivery_fee, "0")
      assert Decimal.equal?(Checkout.fees("10.00", item_count: 1, mode: :pickup).delivery_fee, "0")
      empty = Checkout.fees("0", item_count: 0)
      assert Decimal.equal?(empty.delivery_fee, "0") and Decimal.equal?(empty.service_fee, "0")
      assert Checkout.fees("10.00", item_count: 1, address: "1 Main St") == Checkout.fees("10.00", item_count: 1)
    end

    test "the server's fees are always charged, never the ones the app sent" do
      lines = [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})]

      sent = %{"items_snapshot" => lines, "delivery_fee" => "3.99", "service_fee" => "2.99", "tip" => "1.00",
               "delivery_address" => %{"street" => "1600 Pennsylvania Ave NW, Washington, DC 20500"}}

      for attrs <- [sent, Map.put(sent, "server_pricing", true)] do
        assert {:ok, q} = Checkout.price(attrs)
        assert Decimal.equal?(q.delivery_fee, "5.00") and Decimal.equal?(q.service_fee, "1.50")
        # 6.98 + Stripe's 0.56 + 5.00 + 1.50 + 1.00
        assert Decimal.equal?(q.total, "15.04")
      end

      assert {:ok, pickup} = Checkout.price(Map.merge(sent, %{"server_pricing" => true, "delivery_mode" => "pickup"}))
      assert Decimal.equal?(pickup.delivery_fee, "0")
    end

    test "app requests opt in with serverPricing" do
      base = %{"restaurantId" => "b1", "items" => [%{"itemName" => "Milk", "price" => 3.49, "quantity" => 1}]}
      assert UdoWeb.Api.OrderParams.from_request(Map.put(base, "serverPricing", true))["server_pricing"] == true
      assert UdoWeb.Api.OrderParams.from_request(base)["server_pricing"] == false
    end
  end

  describe "tax" do
    @address %{line1: "1600 Pennsylvania Ave NW", city: "Washington", state: "DC", postal_code: "20500", country: "US"}

    defp lines(totals), do: Enum.map(totals, &%{"line_id" => Ecto.UUID.generate(), "line_total" => &1})
    defp fee_money(delivery, service), do: %{delivery_fee: Decimal.new(delivery), service_fee: Decimal.new(service)}
    # The cache is per user and shared by all tests: each test asks as its own user.
    defp someone, do: "user-#{System.unique_integer([:positive])}"

    defp calc(attrs \\ %{}),
      do: Map.merge(%{id: "taxcalc_1", tax_cents: 64, shipping_tax_cents: 30, expires_at: 1_900_000_000, breakdown: []}, attrs)

    test "which lines go to Stripe is decided in one place: items, the service fee, delivery as shipping; never the tip" do
      request = Payments.tax_lines(lines(["3.49", "0.00", "6.98"]), fee_money("5.00", "1.50"), :grocery)

      # The removed (zero) line is left out; a line is named by its place in the order, not its id.
      assert Enum.map(request.lines, & &1.ref) == ["item-0", "item-2", "service_fee"]
      assert Enum.map(request.lines, & &1.amount_cents) == [349, 698, 150]
      assert request.shipping.amount_cents == 500
      refute Map.has_key?(request, :items_cents)

      # The same basket priced again (new line ids) asks for the same thing: the hold can reuse the page's tax.
      assert Payments.tax_lines(lines(["3.49"]), fee_money("0", "0"), :fixed) == Payments.tax_lines(lines(["3.49"]), fee_money("0", "0"), :fixed)
    end

    test "tax codes come from config, by store kind" do
      old = Application.get_env(:udo, :tax_codes)
      Application.put_env(:udo, :tax_codes, %{grocery: "txcd_grocery", restaurant: "txcd_food", service_fee: "txcd_fee", delivery: "txcd_ship"})
      on_exit(fn -> Application.put_env(:udo, :tax_codes, old) end)

      grocery = Payments.tax_lines(lines(["1.00"]), fee_money("5.00", "1.50"), :grocery)
      assert Enum.map(grocery.lines, & &1.tax_code) == ["txcd_grocery", "txcd_fee"]
      assert grocery.shipping.tax_code == "txcd_ship"
      assert hd(Payments.tax_lines(lines(["1.00"]), fee_money("5.00", "1.50"), :fixed).lines).tax_code == "txcd_food"
    end

    test "the answer is Stripe's, in cents, with its calculation id and expiry" do
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)

      expect(Udo.PaymentsMock, :calculate_tax, fn sent, opts ->
        assert sent == %{lines: request.lines, shipping: request.shipping, address: @address, tax_behavior: "exclusive"}
        assert opts[:timeout] == 5_000
        {:ok, calc()}
      end)

      assert Payments.calculate_tax(request, @address, user_id: someone()) ==
               {:ok, %{tax_cents: 64, shipping_tax_cents: 30, calculation_id: "taxcalc_1", expires_at: 1_900_000_000, breakdown: []}}
    end

    test "there is no other source: unknown options are ignored, there's no fixed rate to fall back on" do
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc()} end)
      assert {:ok, %{calculation_id: "taxcalc_1"}} = Payments.calculate_tax(request, @address, source: :fixed, user_id: someone())
      refute function_exported?(Payments, :fixed_tax, 1)
      refute function_exported?(Payments, :tax_source, 0)
    end

    test "the same request from the same user is answered from the cache; a change asks again" do
      user = someone()
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc()} end)
      assert {:ok, %{calculation_id: "taxcalc_1"}} = Payments.calculate_tax(request, @address, user_id: user)
      assert {:ok, %{calculation_id: "taxcalc_1"}} = Payments.calculate_tax(request, @address, user_id: user)

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc(%{id: "taxcalc_2"})} end)
      assert {:ok, %{calculation_id: "taxcalc_2"}} = Payments.calculate_tax(request, %{@address | postal_code: "20001"}, user_id: user)

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc(%{id: "taxcalc_3"})} end)
      assert {:ok, %{calculation_id: "taxcalc_3"}} = Payments.calculate_tax(request, @address, user_id: user, cache: false)
    end

    test "no address, a bad address and an outage are three different errors, never $0" do
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no call without an address") end)
      assert Payments.calculate_tax(request, nil) == {:error, :no_address}

      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, :bad_address} end)
      assert Payments.calculate_tax(request, @address, user_id: someone()) == {:error, :bad_address}

      for failure <- [{:error, {:network, :timeout}}, {:error, {:stripe, "http_500", nil}}, {:error, :not_configured},
                      {:ok, %{id: nil, tax_cents: 0}}, {:ok, %{id: "taxcalc_x", tax_cents: nil, shipping_tax_cents: 0}}] do
        expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> failure end)
        assert Payments.calculate_tax(request, @address, user_id: someone()) == {:error, :tax_unavailable}
      end

      # Never cached: the next try asks again.
      user = someone()
      expect(Udo.PaymentsMock, :calculate_tax, 2, fn _, _ -> {:error, {:network, :timeout}} end)
      assert Payments.calculate_tax(request, @address, user_id: user) == {:error, :tax_unavailable}
      assert Payments.calculate_tax(request, @address, user_id: user) == {:error, :tax_unavailable}
    end

    test "$0 is only Stripe's own $0 (a state we aren't registered in)" do
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc(%{tax_cents: 0, shipping_tax_cents: 0})} end)
      assert {:ok, %{tax_cents: 0, calculation_id: "taxcalc_1"}} = Payments.calculate_tax(request, @address, user_id: someone())
    end

    test "tax on top or included is a country setting; a country not in it can't be taxed (no call)" do
      request = Payments.tax_lines(lines(["9.13"]), fee_money("5.00", "1.50"), :grocery)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no call for a country we don't tax") end)
      assert Payments.calculate_tax(request, Map.put(@address, :country, "CA"), user_id: someone()) == {:error, :bad_address}

      assert Payments.tax_behavior(@address) == {:ok, "exclusive"}
      assert Payments.check_tax_behavior!() == :ok
      # Our totals add tax on top: "inclusive" stops the server at boot instead of charging wrong.
      assert_raise ArgumentError, ~r/only "exclusive"/, fn -> Payments.check_tax_behavior!(%{"US" => "inclusive"}) end
    end

    test "an empty basket has nothing to tax: an error, not $0" do
      request = Payments.tax_lines([], fee_money("0", "0"), :grocery)
      assert Payments.calculate_tax(request, @address) == {:error, :nothing_to_tax}
    end

    test "line taxes: every line plus the delivery fee's, or nothing at all" do
      expect(Udo.PaymentsMock, :tax_line_items, fn "taxcalc_1", _opts ->
        {:ok, for(i <- 1..25, do: %{ref: "item-#{i}", amount_cents: 100, tax_cents: 6})}
      end)

      taxes = Payments.line_taxes("taxcalc_1", 30)
      assert length(taxes) == 26
      assert hd(taxes) == %{"ref" => "item-1", "amount_cents" => 100, "tax_cents" => 6}
      assert List.last(taxes) == %{"ref" => "delivery_fee", "tax_cents" => 30}

      expect(Udo.PaymentsMock, :tax_line_items, fn "taxcalc_1", _opts -> {:error, {:stripe, "http_500", nil}} end)
      assert Payments.line_taxes("taxcalc_1", 30) == []
      assert Payments.line_taxes(nil, 0) == []
    end

    test "the daily counter adds up in one row, and starts at 0" do
      day = ~D[2026-10-11]
      assert Payments.tax_counts(day) == %{"calls" => 0, "limit_hits" => 0}

      Payments.bump_tax_count("calls", day)
      Payments.bump_tax_count("calls", day)
      Payments.bump_tax_count("limit_hits", day)

      assert Payments.tax_counts(day) == %{"calls" => 2, "limit_hits" => 1}
      assert Payments.tax_counts(Date.add(day, 1)) == %{"calls" => 0, "limit_hits" => 0}
    end
  end

  describe "Checkout" do
    setup do
      Udo.ZoneFixtures.dc_polygon!()
      Udo.ZoneFixtures.stub_google()
      user = user!()
      address = Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

      attrs = %{
        "address_id" => address.id,
        "brand_id" => "brand-1",
        "brand_name" => "Store",
        "delivery_fee" => "5.00",
        "service_fee" => "1.50",
        "tip" => "0.00",
        "delivery_address" => %{"street" => "1 Main St"},
        "items_snapshot" => [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})],
        # The tax the app showed (the test Stripe's answer for 6.98 of milk): the hold's tax gate.
        "shown_tax_cents" => 56
      }

      # Saved carts are priced from the store's catalog.
      store = Udo.CatalogFixtures.store!()
      milk = Udo.CatalogFixtures.product!(store, "Milk", "3.49")
      bread = Udo.CatalogFixtures.product!(store, "Bread", "2.50")

      # An app showing the server's fees: 6.98 + tax 0.56 + 5.00 + 1.50 = 14.04 → hold 1615¢
      {:ok, user: user, attrs: attrs, hold: Payments.hold_cents("14.04"), store: store, milk: milk, bread: bread}
    end

    test "start holds total + buffer with the app metadata", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :create_intent, fn ^hold, %{"app" => "udo", "user_id" => uid}, [] ->
        assert uid == user.id
        {:ok, intent(%{status: "requires_payment_method", amount: hold})}
      end)

      assert {:ok, %{payment_intent_id: "pi_1", client_secret: "pi_1_secret", total: "14.04", hold_amount: "16.15"}} =
               Checkout.start(user, attrs)
    end

    test "an idempotency key is scoped to the user and passed to the processor", %{user: user, attrs: attrs, hold: hold} do
      expected = "intent:#{user.id}:cart-abc123"
      expect(Udo.PaymentsMock, :create_intent, fn ^hold, _meta, [idempotency_key: ^expected] ->
        {:ok, intent(%{status: "requires_payment_method", amount: hold})}
      end)

      assert {:ok, %{payment_intent_id: "pi_1"}} = Checkout.start(user, attrs, %{}, idempotency_key: "cart-abc123")
    end

    test "no key, or one that doesn't look like a client key, holds without one", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :create_intent, 3, fn ^hold, _meta, [] ->
        {:ok, intent(%{status: "requires_payment_method", amount: hold})}
      end)

      assert {:ok, _} = Checkout.start(user, attrs)
      assert {:ok, _} = Checkout.start(user, attrs, %{}, idempotency_key: "short")
      assert {:ok, _} = Checkout.start(user, attrs, %{}, idempotency_key: "has spaces and:colons!")
    end

    test "a key reused with different params still lets the customer pay", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :create_intent, fn ^hold, _meta, [idempotency_key: _] -> {:error, :idempotency_conflict} end)
      expect(Udo.PaymentsMock, :create_intent, fn ^hold, _meta, [] ->
        {:ok, intent(%{id: "pi_2", status: "requires_payment_method", amount: hold})}
      end)

      assert {:ok, %{payment_intent_id: "pi_2"}} = Checkout.start(user, attrs, %{}, idempotency_key: "cart-abc123")
    end

    test "an intent for another amount is refused and released", %{user: user, attrs: attrs} do
      held = intent(%{amount: 999, metadata: %{"user_id" => user.id}})
      expect(Udo.PaymentsMock, :retrieve_intent, 2, fn "pi_1" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", "cancel:pi:pi_1" -> {:ok, %{held | status: "canceled"}} end)

      assert {:error, {:payment_amount_mismatch, 999, _}} = place(user, attrs)
      assert Repo.aggregate(Order, :count) == 0
    end

    test "a card that isn't held yet is refused", %{user: user, attrs: attrs} do
      pending = intent(%{status: "requires_payment_method", metadata: %{"user_id" => user.id}})
      expect(Udo.PaymentsMock, :retrieve_intent, 2, fn "pi_1" -> {:ok, pending} end)

      assert {:error, {:payment_not_authorized, "requires_payment_method"}} = place(user, attrs)
    end

    test "someone else's intent is refused and NOT released", %{user: user, attrs: attrs, hold: hold} do
      theirs = intent(%{amount: hold, metadata: %{"user_id" => "someone-else"}})
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, theirs} end)

      assert {:error, :payment_user_mismatch} = place(user, attrs)
    end

    test "a held card places the order once; repeats return it", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id}})} end)

      assert {:ok, %Order{} = order} = place(user, attrs)
      assert order.payment_status == "authorized"
      assert order.authorized_cents == hold
      assert order.total_amount == Decimal.new("14.04")

      assert {:ok, %Order{id: same}} = place(user, attrs)
      assert same == order.id
      assert Repo.aggregate(Order, :count) == 1
    end

    test "a placed order is offered to workers once; a retry doesn't offer it again", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id}})} end)
      Udo.Orders.subscribe_offers()

      assert {:ok, %Order{id: id}} = place(user, attrs)
      assert_receive {:offer, %{offer_id: ^id, type: "grocery"}}
      refute is_nil(Repo.get!(Order, id).last_offered_at)

      assert {:ok, %Order{id: ^id}} = place(user, attrs)
      refute_receive {:offer, %{offer_id: ^id}}
    end

    test "placing takes the ordered lines out of the cart; a newer line stays", %{user: user, attrs: attrs, hold: hold} = ctx do
      {attrs, cart} = from_cart(ctx)
      {:ok, _bread} = Udo.Carts.add_item(user.id, ctx.store.id, %{product_id: ctx.bread.product.id, name: "Bread", description: "", price: "2.50"})
      Udo.Carts.subscribe(user.id)

      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id}})} end)
      assert {:ok, %Order{}} = place(user, attrs)

      assert Enum.map(Udo.Carts.get_cart(user.id, cart.brand_id).items, & &1.name) == ["Bread"]
      store_id = ctx.store.id
      assert_receive {:cart_updated, ^store_id}

      # A repeat finds the order; nothing else leaves the cart.
      assert {:ok, %Order{}} = place(user, attrs)
      assert Enum.map(Udo.Carts.get_cart(user.id, cart.brand_id).items, & &1.name) == ["Bread"]
    end

    test "a refused order leaves the cart as it was", %{user: user} = ctx do
      {attrs, cart} = from_cart(ctx)
      held = intent(%{amount: 999, metadata: %{"user_id" => user.id}})
      expect(Udo.PaymentsMock, :retrieve_intent, 2, fn "pi_1" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)

      assert {:error, {:payment_amount_mismatch, 999, _}} = place(user, attrs)
      assert length(Udo.Carts.get_cart(user.id, cart.brand_id).items) == 1
    end

    test "someone else's cart is never priced or touched", %{user: user, attrs: attrs, hold: hold} = ctx do
      other = user!()
      {:ok, theirs} = Udo.Carts.add_item(other.id, ctx.store.id, %{product_id: ctx.milk.product.id, name: "Milk", description: "", price: "3.49"})
      attrs = Map.merge(attrs, %{"cart_id" => theirs.cart_id, "cart_item_ids" => [theirs.id]})

      # Refused before any order; the hold is released.
      held = intent(%{amount: hold, metadata: %{"user_id" => user.id}})
      stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
      stub(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)

      assert place(user, attrs) == {:error, :cart_not_found}
      assert Checkout.start(user, attrs) == {:error, :cart_not_found}
      assert length(Udo.Carts.get_cart(other.id, ctx.store.id).items) == 1
      assert Repo.aggregate(Order, :count) == 0
    end

    test "a saved cart is priced from the catalog, never from the client", %{user: user, hold: hold} = ctx do
      {attrs, cart} = from_cart(ctx)
      # The client claims a penny, in its lines and on the cart row itself.
      attrs = put_in(attrs["items_snapshot"], [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "0.01", "qty" => 2})])
      [line] = cart.items
      Repo.update!(Ecto.Changeset.change(line, price: Decimal.new("0.01")))
      test_pid = self()

      expect(Udo.PaymentsMock, :create_intent, fn cents, meta, [] ->
        send(test_pid, {:hold, cents, meta})
        {:ok, intent(%{status: "requires_payment_method", amount: cents, metadata: meta})}
      end)

      assert {:ok, %{total: "14.04"}} = Checkout.start(user, attrs)
      assert_received {:hold, ^hold, %{"cart_sig" => sig}}
      assert is_binary(sig)

      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" ->
        {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id, "cart_sig" => sig}})}
      end)

      assert {:ok, %Order{} = order} = place(user, attrs)
      assert Decimal.equal?(order.total_amount, "14.04")
      assert [%{"unit_price" => "3.49", "qty" => 2}] = order.items_snapshot
    end

    test "a retry after the order was placed returns the same order", %{user: user, hold: hold} = ctx do
      {attrs, _cart} = from_cart(ctx)
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id}})} end)

      assert {:ok, %Order{id: id}} = place(user, attrs)
      # The ordered lines have left the cart; the replay must not reprice it.
      assert Udo.Carts.get_cart(user.id, ctx.store.id).items == []
      assert {:ok, %Order{id: ^id}} = place(user, attrs)
    end

    test "a cart changed after the hold is refused and left alone", %{user: user, hold: hold} = ctx do
      {attrs, cart} = from_cart(ctx)
      {:ok, %{"cart_sig" => sig}} = Checkout.from_server_cart(user, attrs)
      [line] = cart.items
      {:ok, _} = Udo.Carts.set_quantity(user.id, ctx.store.id, line.product_key, 3)

      held = intent(%{amount: hold, metadata: %{"user_id" => user.id, "cart_sig" => sig}})
      stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)

      assert place(user, attrs) == {:error, :cart_changed}
      assert Repo.aggregate(Order, :count) == 0
      assert [%{quantity: 3}] = Udo.Carts.get_cart(user.id, ctx.store.id).items
    end

    test "a hold made before fingerprints were kept is not checked", %{user: user, hold: hold} = ctx do
      {attrs, _cart} = from_cart(ctx)
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id}})} end)
      assert {:ok, %Order{}} = place(user, attrs)
    end

    test "a line the store stopped selling refuses the hold and the order, by name", %{user: user, hold: hold} = ctx do
      {attrs, _cart} = from_cart(ctx)
      Repo.update!(Ecto.Changeset.change(ctx.milk.shelf, is_available: false))

      assert {:error, {:items_unavailable, [%{name: "Milk", cart_item_id: _}]}} = Checkout.start(user, attrs)

      held = intent(%{amount: hold, metadata: %{"user_id" => user.id}})
      stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
      stub(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)
      assert {:error, {:items_unavailable, [%{name: "Milk"}]}} = place(user, attrs)
      assert Repo.aggregate(Order, :count) == 0
    end

    test "an old line without a product id is matched by name and keeps that id", %{user: user} = ctx do
      {:ok, line} = Udo.Carts.add_item(user.id, ctx.store.id, %{brand_id: ctx.store.id, name: "Milk", description: "", price: "9.99"})
      assert line.product_id == nil
      cart = Udo.Carts.get_cart(user.id, ctx.store.id)

      assert {:ok, %{"items_snapshot" => [%{"unit_price" => "3.49", "product_id" => id}]}} =
               Checkout.from_server_cart(user, %{"cart_id" => cart.id, "cart_item_ids" => [line.id]})

      assert id == ctx.milk.product.id
      assert [%{product_id: ^id, price: price}] = Udo.Carts.get_cart(user.id, ctx.store.id).items
      assert Decimal.equal?(price, "3.49")
    end

    test "an old line with no match, or two, has to be re-added", %{user: user} = ctx do
      {:ok, mystery} = Udo.Carts.add_item(user.id, ctx.store.id, %{brand_id: ctx.store.id, name: "Mystery", description: "", price: "1.00"})
      cart = Udo.Carts.get_cart(user.id, ctx.store.id)
      attrs = %{"cart_id" => cart.id, "cart_item_ids" => [mystery.id]}
      assert {:error, {:items_unavailable, [%{name: "Mystery"}]}} = Checkout.from_server_cart(user, attrs)

      # Two products named Bread: no guessing.
      Udo.CatalogFixtures.product!(ctx.store, "Bread", "3.10", description: "rye")
      {:ok, bread} = Udo.Carts.add_item(user.id, ctx.store.id, %{brand_id: ctx.store.id, name: "Bread", description: "old", price: "1.00"})
      attrs = %{"cart_id" => cart.id, "cart_item_ids" => [bread.id]}
      assert {:error, {:items_unavailable, [%{name: "Bread"}]}} = Checkout.from_server_cart(user, attrs)
    end

    test "the web's order lines are built exactly as before", ctx do
      {_attrs, cart} = from_cart(ctx)
      attrs = UdoWeb.CheckoutAttrs.build(cart, ctx.store.id, "Fresh Mart", %{delivery_fee: 5, service_fee: 1.5, tip: 0, address: "1 Main St"})

      assert Enum.map(attrs["items_snapshot"], &Map.delete(&1, "line_id")) == [
               %{
                 "product_id" => ctx.milk.product.id,
                 "name" => "Milk",
                 "price" => 3.49,
                 "unit_price" => "3.49",
                 "qty" => 2,
                 "line_total" => "6.98",
                 "image_url" => "",
                 "note" => "",
                 "description" => "",
                 "sold_by_weight" => false,
                 "unit" => nil,
                 "pick_status" => "pending",
                 "version" => 0
               }
             ]
    end

    test "no intent id, no order", %{user: user, attrs: attrs} do
      assert Checkout.place_order(user, attrs, nil) == {:error, :payment_required}
    end

    defp place(user, attrs) do
      Checkout.place_order(user, attrs, "pi_1")
    end

    # The same order, bought from a saved cart (2 × Milk), as the web checkout sends it.
    defp from_cart(%{user: user, attrs: attrs, store: store, milk: milk}) do
      {:ok, line} = Udo.Carts.add_item(user.id, store.id, %{product_id: milk.product.id, name: "Milk", description: "", price: "3.49"})
      {:ok, _} = Udo.Carts.set_quantity(user.id, store.id, line.product_key, 2)
      cart = Udo.Carts.get_cart(user.id, store.id)
      {Map.merge(attrs, %{"cart_id" => cart.id, "cart_item_ids" => Enum.map(cart.items, & &1.id)}), cart}
    end
  end

  # Grocery settings with `overrides`, and the fees they give, in cents.
  defp grocery(overrides), do: Map.merge(Checkout.pricing_defaults(), overrides)

  defp fees_cents(subtotal, units, miles, p, opts \\ []) do
    f = Checkout.fees(subtotal, [item_count: units, miles: miles, kind: :grocery, pricing: p] ++ opts)
    {Payments.cents(f.delivery_fee), Payments.cents(f.service_fee)}
  end

  defp milk_lines(qty), do: [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => qty})]

  describe "grocery pricing (/a/pricing)" do
    test "defaults are today's prices: $5.00 + $1.50, driver $7.00 + $0.50 per unit" do
      assert fees_cents("20.00", 3, nil, grocery(%{})) == {500, 150}
      assert fees_cents("20.00", 3, 12.0, grocery(%{})) == {500, 150}
      assert Checkout.driver_pay(:grocery, 3, 4.0, grocery(%{})) == 850
      assert Checkout.pricing() == Checkout.pricing_defaults()
    end

    test "no items, no fees" do
      assert fees_cents("0", 0, 3.0, grocery(%{"min_fees_cents" => 1000})) == {0, 0}
    end

    test "per mile after the included miles, the miles default, then the cap" do
      p = grocery(%{"delivery_per_mile_cents" => 100, "included_miles" => 2})
      assert fees_cents("20.00", 1, 5.5, p) == {850, 150}
      assert fees_cents("20.00", 1, 1.0, p) == {500, 150}
      # Unknown distance (cart drawer): default 3 miles.
      assert fees_cents("20.00", 1, nil, p) == {600, 150}
      assert fees_cents("20.00", 1, 9.0, Map.put(p, "max_delivery_cents", 700)) == {700, 150}
    end

    test "per mile × exact miles is rounded to the cent once" do
      assert fees_cents("20.00", 1, 1.5151, grocery(%{"delivery_per_mile_cents" => 33})) == {550, 150}
    end

    test "free delivery wins: it's never topped back up by the min fees" do
      p = grocery(%{"free_delivery_over_cents" => 3000, "min_fees_cents" => 1000})
      # Over $30: delivery $0, the min applies to the service fee alone.
      assert fees_cents("40.00", 2, 3.0, p) == {0, 1000}
      # Under: 5.00 + 1.50 = 6.50, topped up to 10.00 on the service fee.
      assert fees_cents("20.00", 2, 3.0, p) == {500, 500}
      # Pickup: no delivery fee, same min on the service fee.
      assert fees_cents("20.00", 2, 3.0, p, mode: "pickup") == {0, 1000}
    end

    test "service: flat + percent within min/max, then per item and the small-order fee" do
      p =
        grocery(%{
          "service_bps" => 500,
          "service_min_cents" => 200,
          "service_max_cents" => 300,
          "customer_per_item_cents" => 10,
          "small_order_under_cents" => 1500,
          "small_order_fee_cents" => 199
        })

      # 1.50 + 5% of 10.00 = 2.00 (the min) + 4 × 0.10 + small-order 1.99
      assert fees_cents("10.00", 4, 3.0, p) == {500, 439}
      # 1.50 + 5.00 = 6.50, capped at 3.00, + 0.40; not a small order
      assert fees_cents("100.00", 4, 3.0, p) == {500, 340}
    end

    test "driver pay: base + per item + per mile, at least the min; fixed is $7 + $0.50/unit" do
      p = grocery(%{"driver_per_mile_cents" => 100})
      assert Checkout.driver_pay(:grocery, 2, 3.0, p) == 700 + 100 + 300
      assert Checkout.driver_pay(:grocery, 2, nil, p) == 700 + 100 + 300
      assert Checkout.driver_pay(:grocery, 2, 3.0, Map.put(p, "driver_min_cents", 2000)) == 2000
      assert Checkout.driver_pay(:fixed, 3, 99.0) == 850
    end

    test "saving: a blank optional box stays 'off', a typed 0 is $0, required boxes can't be blank" do
      store = Udo.CatalogFixtures.store!()

      assert {:ok, s} = Checkout.update_pricing(%{"max_delivery_cents" => "", "delivery_per_mile_cents" => "$1.00"})
      assert s["max_delivery_cents"] == nil
      assert s["delivery_per_mile_cents"] == 100
      # No cap: 10 miles is 5.00 + 10.00.
      assert Decimal.equal?(Checkout.fees("20.00", item_count: 1, brand_id: store.id, miles: 10.0).delivery_fee, "15.00")

      assert {:ok, %{"max_delivery_cents" => 0}} = Checkout.update_pricing(%{"max_delivery_cents" => "0"})
      assert Decimal.equal?(Checkout.fees("20.00", item_count: 1, brand_id: store.id, miles: 10.0).delivery_fee, "0")

      assert {:error, errors} =
               Checkout.update_pricing(%{"delivery_base_cents" => "", "service_flat_cents" => "-1", "service_bps" => "150", "driver_base_cents" => "abc"})

      assert errors == %{
               "delivery_base_cents" => "enter a number",
               "service_flat_cents" => "can't be below 0",
               "service_bps" => "max 100%",
               "driver_base_cents" => "enter a number"
             }

      # Nothing was saved.
      assert Checkout.pricing()["delivery_base_cents"] == 500

      assert {:ok, s} = Checkout.update_pricing(%{"service_bps" => "1.5%", "included_miles" => "2.5"})
      assert s["service_bps"] == 150 and s["included_miles"] == 2.5
      assert %{"service_bps" => "1.5", "delivery_per_mile_cents" => "1.00", "max_delivery_cents" => "0.00", "service_min_cents" => ""} =
               Checkout.pricing_form(s)
    end

    test "restaurants, other types and unknown brands keep $5.00 + $1.50 and $7 + $0.50/unit after grocery prices change" do
      assert {:ok, _} =
               Checkout.update_pricing(%{
                 "delivery_base_cents" => "9.00",
                 "service_flat_cents" => "4.00",
                 "driver_base_cents" => "2.00",
                 "driver_per_item_cents" => "0"
               })

      grocery = Udo.CatalogFixtures.store!()
      restaurant = Udo.CatalogFixtures.store!(%{name: "Taco Spot", brand_type: "restaurant"})
      convenience = Udo.CatalogFixtures.store!(%{name: "Corner", brand_type: "convenience"})

      assert Checkout.pricing_kind(grocery.id) == :grocery
      g = Checkout.fees("20.00", item_count: 3, brand_id: grocery.id)
      assert Decimal.equal?(g.delivery_fee, "9.00") and Decimal.equal?(g.service_fee, "4.00")

      for id <- [restaurant.id, convenience.id, "no-such-brand", nil] do
        assert Checkout.pricing_kind(id) == :fixed
        f = Checkout.fees("20.00", item_count: 3, brand_id: id)
        assert Decimal.equal?(f.delivery_fee, "5.00") and Decimal.equal?(f.service_fee, "1.50")
      end

      # A whole restaurant order, priced by the server.
      q = Checkout.price(%{"brand_id" => restaurant.id, "items_snapshot" => milk_lines(3), "tip" => "0"})
      assert Decimal.equal?(q.delivery_fee, "5.00") and Decimal.equal?(q.service_fee, "1.50")

      # Driver pay on the offer: 3 units.
      order = fn brand -> %Order{brand_id: brand.id, items_snapshot: milk_lines(3), tip: Decimal.new("0"), delivery_address: %{}} end
      assert Udo.Orders.offer_pay(order.(restaurant)).base == "8.50"
      assert Udo.Orders.offer_pay(order.(grocery)).base == "2.00"
    end

    test "old app builds are never charged more than the fees they showed" do
      Udo.ZoneFixtures.dc_polygon!()
      Udo.ZoneFixtures.stub_google()
      user = user!()
      address = Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      sent = %{"address_id" => address.id, "brand_id" => "brand-1", "items_snapshot" => milk_lines(2), "tip" => "0.00"}

      # Showed 3.00 in fees, the server charges 6.50: asked to update, no hold.
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
      assert Checkout.start(user, Map.merge(sent, %{"delivery_fee" => "2.00", "service_fee" => "1.00"})) == {:error, :update_app}
      assert UdoWeb.Api.PaymentErrors.message(:update_app) =~ "update BigShift"

      # Showed more than the server's fees: charged the server's.
      expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [] -> {:ok, intent(%{status: "requires_payment_method", amount: cents})} end)
      assert {:ok, %{total: "14.04"}} =
               Checkout.start(user, Map.merge(sent, %{"delivery_fee" => "9.00", "service_fee" => "1.50", "shown_tax_cents" => 56}))
    end

    test "road miles are worked out once at the hold and carried to the order and the offer" do
      %{user: user, attrs: attrs} = road_setup!()
      assert {:ok, _} = Checkout.update_pricing(%{"delivery_per_mile_cents" => "2.00", "driver_per_mile_cents" => "1.00"})

      # Branch at 38.9, -77.03 → the White House, by road (the stub: straight × 1.25).
      miles = Udo.ZoneFixtures.road_miles({38.9, -77.03}, Udo.ZoneFixtures.white_house())
      delivery = 500 + round(200 * miles)

      {hold, meta} = hold!(user, attrs)
      assert_received {:google_called, "routes", %{"fieldmask" => "routes.distanceMeters"}}
      assert meta["miles_to"] == "38.8977,-77.0365"

      # The order doesn't ask Google again: it reads the hold. Google is down now.
      Udo.ZoneFixtures.stub_google(%{"routes" => fn _ -> :timeout end})
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: meta})} end)
      assert {:ok, %Order{} = order} = Checkout.place_order(user, attrs, "pi_1")
      refute_received {:google_called, "routes", _}

      assert Payments.cents(order.delivery_fee) == delivery
      assert order.authorized_cents == hold
      assert_in_delta order.delivery_address["road_miles"], miles, 1.0e-9

      # The driver offer reads the saved miles too, the same on every repeat.
      offer = Udo.Orders.offer(Repo.get!(Order, order.id))
      assert offer.base_pay == Payments.cents_to_money(700 + 50 * 2 + round(100 * miles))
      assert Udo.Orders.offer(Repo.get!(Order, order.id)).base_pay == offer.base_pay
      refute_received {:google_called, "routes", _}
    end

    test "Google down at the hold: straight line × 1.3, and checkout still works" do
      %{user: user, attrs: attrs} = road_setup!()
      Udo.ZoneFixtures.stub_google(%{"routes" => fn _ -> :timeout end})
      assert {:ok, _} = Checkout.update_pricing(%{"delivery_per_mile_cents" => "1.00"})

      {lat, lng} = Udo.ZoneFixtures.white_house()
      miles = Udo.Geofencing.haversine_miles(38.9, -77.03, lat, lng) * 1.3

      {hold, meta} = hold!(user, attrs)
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: hold, metadata: meta})} end)
      assert {:ok, order} = Checkout.place_order(user, attrs, "pi_1")
      assert Payments.cents(order.delivery_fee) == 500 + round(100 * miles)
    end

    test "road miles sent by the client are ignored" do
      %{user: user, attrs: attrs} = road_setup!()
      assert {:ok, _} = Checkout.update_pricing(%{"delivery_per_mile_cents" => "2.00"})
      cheat = put_in(attrs["delivery_address"]["road_miles"], 0.0)

      {_hold, meta} = hold!(user, cheat)
      {miles, _} = Float.parse(meta["miles"])
      assert_in_delta miles, Udo.ZoneFixtures.road_miles({38.9, -77.03}, Udo.ZoneFixtures.white_house()), 1.0e-9
    end

    test "an order for a different address than the hold is refused, and the hold released" do
      %{user: user, attrs: attrs} = road_setup!()
      {hold, meta} = hold!(user, attrs)

      # The hold was priced for somewhere else.
      held = intent(%{amount: hold, metadata: Map.put(meta, "miles_to", "38.95,-77.0")})
      stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)

      assert Checkout.place_order(user, attrs, "pi_1") == {:error, :address_changed}
      assert Repo.aggregate(Order, :count) == 0
      assert UdoWeb.Api.PaymentErrors.message(:address_changed) =~ "address changed"
    end

    test "picking updates can't change the saved delivery address (its road miles stay)" do
      changeset = Order.pick_changeset(%Order{status: "pending", delivery_address: %{"road_miles" => 3.2}}, %{delivery_address: %{}})
      refute Map.has_key?(changeset.changes, :delivery_address)
    end
  end

  # A grocery store with a located branch, a customer at the White House, and order attrs.
  defp road_setup! do
    Udo.ZoneFixtures.dc_polygon!()
    Udo.ZoneFixtures.stub_google()
    user = user!()
    address = Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
    store = mock_store!("grocery")

    attrs = %{"address_id" => address.id, "brand_id" => store.id, "brand_name" => "Fresh Mart", "server_pricing" => true,
              "items_snapshot" => milk_lines(2), "tip" => "0.00", "delivery_address" => %{"street" => "1600 Pennsylvania Ave NW"},
              "shown_tax_cents" => 56}

    %{user: user, attrs: attrs, store: store}
  end

  # Holds the card for `attrs`; returns the cents and the metadata kept on the hold.
  defp hold!(user, attrs) do
    test_pid = self()

    expect(Udo.PaymentsMock, :create_intent, fn cents, meta, [] ->
      send(test_pid, {:hold, cents, meta})
      {:ok, intent(%{status: "requires_payment_method", amount: cents, metadata: meta})}
    end)

    assert {:ok, _} = Checkout.start(user, attrs)
    assert_received {:hold, cents, meta}
    {cents, meta}
  end

  describe "capture" do
    # Stripe keeps an idempotency key about 24 hours. A retry after that, of a capture that
    # went through but whose answer was lost, gets an error instead of the first answer.
    test "a capture error on a payment that already went through marks the order captured, with no alert" do
      order = paid_order!(user!())

      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", _cents, _key -> {:error, {:unexpected_state, "succeeded"}} end)
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{status: "succeeded"})} end)

      log = ExUnit.CaptureLog.capture_log(fn -> assert Payments.capture(order) == :ok end)

      assert Repo.get!(Order, order.id).payment_status == "captured"
      refute log =~ "[payments]"
    end

    test "a capture that fails while the payment is still held stays authorized, for the sweeper to retry" do
      order = paid_order!(user!())

      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", _cents, _key -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{status: "requires_capture"})} end)

      assert {:error, {:network, :timeout}} = Payments.capture(order)
      assert Repo.get!(Order, order.id).payment_status == "authorized"
    end
  end

  describe "picking with a card hold" do
    test "a worker can't claim an order whose hold isn't valid" do
      order = paid_order!(user!(), "pi_1", "canceled")
      assert Picking.claim(order.id, provider!()) == {:error, :payment_not_authorized}
    end

    test "a basket over the hold is refused" do
      customer = user!()
      worker = provider!()
      order = paid_order!(customer)
      {:ok, order} = Picking.claim(order.id, worker)

      # 2 lb ordered; 8 lb (under the 3× + 2 typo cap) would cost more than the 15% buffer allows
      bananas = line(order, "Bananas")

      assert Picking.update_item(order.id, worker, bananas["line_id"],
               %{"status" => "found", "weight" => "8", "base_version" => bananas["version"]}) ==
               {:error, :over_authorization}
    end

    test "a cancel releases the hold" do
      customer = user!()
      order = paid_order!(customer)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", key -> assert key == "cancel:#{order.id}"; {:ok, intent(%{status: "canceled"})} end)

      {:ok, _} = Picking.customer_cancel(order.id, customer)
      assert Repo.get!(Order, order.id).payment_status == "canceled"
    end
  end

  describe "webhooks" do
    @secret "whsec_test"

    defp signed(event, t \\ System.os_time(:second)) do
      payload = Jason.encode!(event)
      sig = :crypto.mac(:hmac, :sha256, @secret, "#{t}.#{payload}") |> Base.encode16(case: :lower)
      {payload, "t=#{t},v1=#{sig}"}
    end

    defp event(type, id), do: %{"type" => type, "data" => %{"object" => %{"id" => id}}}

    test "only Stripe's signature is accepted, and not a stale one" do
      {payload, header} = signed(event("payment_intent.succeeded", "pi_1"))
      assert {:ok, %{"type" => "payment_intent.succeeded"}} = Webhook.verify(payload, header, @secret)
      assert Webhook.verify(payload <> " ", header, @secret) == {:error, :invalid_signature}
      assert Webhook.verify(payload, header, "whsec_other") == {:error, :invalid_signature}

      {old_payload, old_header} = signed(event("payment_intent.succeeded", "pi_1"), System.os_time(:second) - 600)
      assert Webhook.verify(old_payload, old_header, @secret) == {:error, :invalid_signature}
    end

    test "events for intents with no order are ignored" do
      assert Webhook.handle(event("payment_intent.succeeded", "pi_unknown")) == :ok
    end

    test "a status only moves forward, so replays and late events change nothing" do
      order = paid_order!(user!())
      :ok = Webhook.handle(event("payment_intent.succeeded", "pi_1"))
      captured = Repo.get!(Order, order.id)
      assert captured.payment_status == "captured"

      :ok = Webhook.handle(event("payment_intent.amount_capturable_updated", "pi_1"))
      :ok = Webhook.handle(event("payment_intent.succeeded", "pi_1"))
      assert Repo.get!(Order, order.id).payment_status == "captured"
      assert Repo.get!(Order, order.id).rev == captured.rev
    end

    test "a canceled hold cancels an open order, and nobody can claim it" do
      order = paid_order!(user!())
      Picking.subscribe(order.id)

      :ok = Webhook.handle(event("payment_intent.canceled", "pi_1"))

      order = Repo.get!(Order, order.id)
      assert order.status == "cancelled"
      assert order.cancelled_by == "payment"
      assert order.payment_status == "canceled"
      assert_receive {:picking_event, %{order: %Order{status: "cancelled"}}}
      assert Picking.claim(order.id, provider!()) == {:error, :not_claimable}
    end

    test "the endpoint answers 200 to a signed event and 400 to a bad signature", %{} do
      {payload, header} = signed(event("payment_intent.succeeded", "pi_nobody"))

      conn =
        Phoenix.ConnTest.build_conn()
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_req_header("stripe-signature", header)
        |> Phoenix.ConnTest.dispatch(UdoWeb.Endpoint, :post, "/api/v1/stripe/webhook", payload)

      assert conn.status == 200

      bad =
        Phoenix.ConnTest.build_conn()
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_req_header("stripe-signature", "t=1,v1=nope")
        |> Phoenix.ConnTest.dispatch(UdoWeb.Endpoint, :post, "/api/v1/stripe/webhook", payload)

      assert bad.status == 400
    end
  end

  describe "sweeper" do
    test "retries a missed release with the same key, and stops once Stripe says it's canceled" do
      customer = user!()
      order = paid_order!(customer)
      long_ago = DateTime.add(DateTime.utc_now(), -120, :second) |> DateTime.truncate(:second)

      # Cancelled while Stripe was down: the release failed, the hold is still on.
      stub(Udo.PaymentsMock, :cancel_intent, fn _, _ -> {:error, {:network, :timeout}} end)
      stub(Udo.PaymentsMock, :retrieve_intent, fn _ -> {:ok, intent(%{status: "requires_capture"})} end)
      {:ok, _} = Picking.customer_cancel(order.id, customer)
      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [cancelled_at: long_ago])
      assert Repo.get!(Order, order.id).payment_status == "authorized"

      # Next pass: Stripe answers "already canceled" (e.g. after its 24h key window) → done, not a loop.
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", key ->
        assert key == "cancel:#{order.id}"
        {:error, {:unexpected_state, "canceled"}}
      end)

      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{status: "canceled"})} end)

      assert %{voids: 1} = Sweeper.sweep(DateTime.utc_now(), orphans: false)
      assert Repo.get!(Order, order.id).payment_status == "canceled"
      assert %{voids: 0} = Sweeper.sweep(DateTime.utc_now(), orphans: false)
    end

    test "releases holds with no order after 30 minutes, and leaves newer ones" do
      paid_order!(user!(), "pi_has_order")
      now = System.os_time(:second)

      expect(Udo.PaymentsMock, :search_intents, fn query ->
        assert query == Payments.held_intents_query()

        {:ok,
         [
           intent(%{id: "pi_old", created: now - 31 * 60}),
           intent(%{id: "pi_new", created: now - 5 * 60}),
           intent(%{id: "pi_has_order", created: now - 60 * 60})
         ]}
      end)

      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_old", "cancel:pi:pi_old" -> {:ok, intent(%{status: "canceled"})} end)

      assert %{orphans: 1} = Sweeper.sweep(DateTime.utc_now(), orphans: true)
    end
  end

  describe "boot guard" do
    test "a live key needs PAYMENTS_LIVE=true" do
      assert {:error, _} = Guard.check("sk_live_abc", nil)
      assert {:error, _} = Guard.check("rk_live_abc", "false")
      assert Guard.check("sk_live_abc", "true") == :ok
      assert Guard.check("sk_test_abc", nil) == :ok
      assert Guard.check(nil, nil) == :ok
      assert_raise RuntimeError, ~r/live key/, fn -> Guard.check!("sk_live_abc", nil) end
    end

    test "a test/live mix-up between the secret and publishable keys is a mismatch" do
      assert Guard.key_mode_mismatch?("sk_test_abc", "pk_live_abc")
      assert Guard.key_mode_mismatch?("sk_live_abc", "pk_test_abc")
      assert Guard.key_mode_mismatch?("rk_live_abc", "pk_test_abc")
      refute Guard.key_mode_mismatch?("sk_test_abc", "pk_test_abc")
      refute Guard.key_mode_mismatch?("rk_live_abc", "pk_live_abc")
    end

    test "missing or blank keys are not configured, not a mismatch" do
      refute Guard.key_mode_mismatch?(nil, "pk_live_abc")
      refute Guard.key_mode_mismatch?("sk_test_abc", nil)
      refute Guard.key_mode_mismatch?("", "")
      refute Guard.key_mode_mismatch?(nil, nil)
      assert Guard.warn_key_mismatch(secret_key: "sk_test_abc", publishable_key: "pk_live_abc") == :ok
      assert Guard.warn_key_mismatch([]) == :ok
    end

    test "the publishable key is nil when blank or the wrong mode" do
      assert Payments.publishable_key(secret_key: "sk_test_a", publishable_key: "pk_test_b") == "pk_test_b"
      assert Payments.publishable_key(secret_key: "sk_test_a", publishable_key: "pk_live_b") == nil
      assert Payments.publishable_key(secret_key: "sk_test_a", publishable_key: "  ") == nil
      assert Payments.publishable_key(secret_key: "sk_test_a", publishable_key: nil) == nil
      assert Payments.publishable_key([]) == nil
    end
  end
end

defmodule Udo.PaymentsKeyConfigTest do
  # Changes the global :stripe config, so it can't run alongside other tests.
  use Udo.DataCase, async: false

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Payments.Checkout

  setup :verify_on_exit!

  setup do
    Udo.ZoneFixtures.dc_polygon!()
    Udo.ZoneFixtures.stub_google()
    user = user!()
    address = Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

    attrs = %{
      "address_id" => address.id,
      "brand_id" => "brand-1",
      "brand_name" => "Store",
      "delivery_fee" => "5.00",
      "service_fee" => "1.50",
      "tip" => "0.00",
      "delivery_address" => %{"street" => "1 Main St"},
      "items_snapshot" => [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})],
      "shown_tax_cents" => 56
    }

    stripe = Application.get_env(:udo, :stripe)
    on_exit(fn -> Application.put_env(:udo, :stripe, stripe) end)
    {:ok, user: user, attrs: attrs, stripe: stripe}
  end

  for {label, pk} <- [{"blank publishable key", ""}, {"live publishable key with a test secret key", "pk_live_x"}] do
    test "a #{label} refuses checkout before any hold", %{user: user, attrs: attrs, stripe: stripe} do
      Application.put_env(:udo, :stripe, Keyword.put(stripe, :publishable_key, unquote(pk)))
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no intent without a usable key") end)

      assert Checkout.start(user, attrs) == {:error, :not_configured}
    end
  end
end
