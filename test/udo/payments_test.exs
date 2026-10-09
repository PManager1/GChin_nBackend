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
    Map.merge(
      %{id: "pi_1", status: "requires_capture", amount: 0, amount_received: 0, client_secret: "pi_1_secret",
        created: System.os_time(:second), metadata: %{}},
      attrs
    )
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
    test "one placeholder rule: $5.00 delivery, $1.50 service, tax from Totals" do
      f = Checkout.fees(Decimal.new("57.94"), item_count: 3)
      assert Decimal.equal?(f.delivery_fee, "5.00")
      assert Decimal.equal?(f.service_fee, "1.50")
      # The Aldi order: 8% of 57.94 = 4.6352, shown and charged as 4.64.
      assert Decimal.equal?(f.tax, "4.64")
      assert Decimal.equal?(f.tax, Udo.Picking.Totals.tax("57.94"))
    end

    test "pickup has no delivery fee; an empty cart has no fees; the address is ignored for now" do
      assert Decimal.equal?(Checkout.fees("10.00", item_count: 1, mode: "pickup").delivery_fee, "0")
      assert Decimal.equal?(Checkout.fees("10.00", item_count: 1, mode: :pickup).delivery_fee, "0")
      empty = Checkout.fees("0", item_count: 0)
      assert Decimal.equal?(empty.delivery_fee, "0") and Decimal.equal?(empty.service_fee, "0")
      assert Checkout.fees("10.00", item_count: 1, address: "1 Main St") == Checkout.fees("10.00", item_count: 1)
    end

    test "server_pricing replaces the fees the client sent; without it they are kept (old app builds)" do
      lines = [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})]
      sent = %{"items_snapshot" => lines, "delivery_fee" => "3.99", "service_fee" => "2.99", "tip" => "1.00"}

      old = Checkout.priced(sent)
      assert Decimal.equal?(old["delivery_fee"], "3.99") and Decimal.equal?(old["service_fee"], "2.99")
      # 6.98 + 0.56 tax + 3.99 + 2.99 + 1.00
      assert Decimal.equal?(old["total_amount"], "15.52")

      new = Checkout.priced(Map.put(sent, "server_pricing", true))
      assert Decimal.equal?(new["delivery_fee"], "5.00") and Decimal.equal?(new["service_fee"], "1.50")
      # 6.98 + 0.56 + 5.00 + 1.50 + 1.00
      assert Decimal.equal?(new["total_amount"], "15.04")

      pickup = Checkout.priced(Map.merge(sent, %{"server_pricing" => true, "delivery_mode" => "pickup"}))
      assert Decimal.equal?(pickup["delivery_fee"], "0")
    end

    test "app requests opt in with serverPricing" do
      base = %{"restaurantId" => "b1", "items" => [%{"itemName" => "Milk", "price" => 3.49, "quantity" => 1}]}
      assert UdoWeb.Api.OrderParams.from_request(Map.put(base, "serverPricing", true))["server_pricing"] == true
      assert UdoWeb.Api.OrderParams.from_request(base)["server_pricing"] == false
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
        "delivery_fee" => "2.00",
        "service_fee" => "1.00",
        "tip" => "0.00",
        "delivery_address" => %{"street" => "1 Main St"},
        "items_snapshot" => [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})]
      }

      # Saved carts are priced from the store's catalog.
      store = Udo.CatalogFixtures.store!()
      milk = Udo.CatalogFixtures.product!(store, "Milk", "3.49")
      bread = Udo.CatalogFixtures.product!(store, "Bread", "2.50")

      # 6.98 + tax 0.56 + 3.00 = 10.54 → hold 1213¢
      {:ok, user: user, attrs: attrs, hold: Payments.hold_cents("10.54"), store: store, milk: milk, bread: bread}
    end

    test "start holds total + buffer with the app metadata", %{user: user, attrs: attrs, hold: hold} do
      expect(Udo.PaymentsMock, :create_intent, fn ^hold, %{"app" => "udo", "user_id" => uid}, [] ->
        assert uid == user.id
        {:ok, intent(%{status: "requires_payment_method", amount: hold})}
      end)

      assert {:ok, %{payment_intent_id: "pi_1", client_secret: "pi_1_secret", total: "10.54", hold_amount: "12.13"}} =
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
      assert order.total_amount == Decimal.new("10.54")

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

      assert {:ok, %{total: "10.54"}} = Checkout.start(user, attrs)
      assert_received {:hold, ^hold, %{"cart_sig" => sig}}
      assert is_binary(sig)

      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" ->
        {:ok, intent(%{amount: hold, metadata: %{"user_id" => user.id, "cart_sig" => sig}})}
      end)

      assert {:ok, %Order{} = order} = place(user, attrs)
      assert Decimal.equal?(order.total_amount, "10.54")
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
      "delivery_fee" => "2.00",
      "service_fee" => "1.00",
      "tip" => "0.00",
      "delivery_address" => %{"street" => "1 Main St"},
      "items_snapshot" => [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})]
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
