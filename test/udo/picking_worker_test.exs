defmodule Udo.PickingWorkerTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.Picking
  alias Udo.Orders.Order

  setup do
    customer = user!()
    worker = provider!()
    {:ok, order} = Picking.claim(order!(customer).id, worker)
    {:ok, customer: customer, worker: worker, order: order}
  end

  defp pick(order, worker, name, params) do
    item = line(order, name)
    Picking.update_item(order.id, worker, item["line_id"], Map.put_new(params, "base_version", item["version"]))
  end

  describe "claim/2" do
    test "takes the order once, captures checkout totals, repeats are no-ops", ctx do
      %{order: order, worker: worker} = ctx

      assert order.status == "picking"
      assert order.shopper_id == worker.id
      assert order.checkout_totals["total_amount"] == "13.16"
      rev = order.rev

      assert {:ok, %Order{rev: ^rev}} = Picking.claim(order.id, worker)
      assert Picking.claim(order.id, provider!("Other")) == {:error, :claimed_by_other}
    end

    test "a cancelled order can't be claimed", %{customer: customer} do
      {:ok, cancelled} = Picking.customer_cancel(order!(customer).id, customer)
      assert Picking.claim(cancelled.id, provider!()) == {:error, :not_claimable}
    end

    test "one order at a time: a busy worker can't claim another until theirs is given back", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      next = order!(customer)

      assert Udo.Orders.busy?(worker.id)
      assert Picking.claim(next.id, worker) == {:error, :busy}
      assert Repo.get!(Order, next.id).shopper_id == nil

      {:ok, _} = Picking.unclaim(order.id, worker)
      refute Udo.Orders.busy?(worker.id)
      assert {:ok, %Order{shopper_id: shopper_id}} = Picking.claim(next.id, worker)
      assert shopper_id == worker.id
    end
  end

  describe "update_item/4" do
    test "the server decides found vs short from quantity_picked", %{order: order, worker: worker} do
      {:ok, order} = pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 1})
      milk = line(order, "Milk")
      assert milk["pick_status"] == "short"
      assert milk["quantity_picked"] == 1
      assert milk["line_total"] == "3.49"

      {:ok, order} = pick(order, worker, "Bread", %{"status" => "found"})
      assert line(order, "Bread")["pick_status"] == "found"

      # 3.49 + 1.25 + 1.18 (bananas still as requested) = 5.92; tax 0.47; + 3.00 = 9.39
      assert order.estimated_total == Decimal.new("9.39")
      # Checkout money is frozen after the claim.
      assert order.total_amount == Decimal.new("13.16")
    end

    test "by-weight lines take a weight; over the soft cap is flagged, over the hard cap refused", ctx do
      %{order: order, worker: worker} = ctx

      assert pick(order, worker, "Bananas", %{"status" => "found"}) == {:error, :weight_required}
      assert pick(order, worker, "Bananas", %{"status" => "found", "weight" => "9"}) == {:error, :weight_out_of_range}

      {:ok, order} = pick(order, worker, "Bananas", %{"status" => "found", "weight" => "2.6"})
      assert %{"weight" => "2.6", "weight_flag" => false, "line_total" => "1.53"} = line(order, "Bananas")

      {:ok, order} = pick(order, worker, "Bananas", %{"status" => "found", "weight" => "3.5"})
      assert line(order, "Bananas")["weight_flag"] == true
    end

    test "quantity outside 1..qty is refused", %{order: order, worker: worker} do
      assert pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 3}) == {:error, :invalid_quantity}
      assert pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 0}) == {:error, :invalid_quantity}
    end

    test "out of stock keeps the reason and note, and costs nothing", %{order: order, worker: worker} do
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "out_of_stock", "note" => "  Shelf empty  "})

      assert %{"pick_status" => "out_of_stock", "reason" => "Out of stock", "worker_note" => "Shelf empty",
               "line_total" => "0.00"} = line(order, "Bread")
    end

    test "a retry with the same client_op_id is answered with the current state, even with a stale base", ctx do
      %{order: order, worker: worker} = ctx
      milk = line(order, "Milk")
      params = %{"status" => "found", "base_version" => milk["version"], "client_op_id" => "op-1"}

      {:ok, after_first} = Picking.update_item(order.id, worker, milk["line_id"], params)
      {:ok, after_retry} = Picking.update_item(order.id, worker, milk["line_id"], params)

      assert after_retry.rev == after_first.rev
      assert line(after_retry, "Milk")["version"] == milk["version"] + 1
    end

    test "an older op (new id, stale base_version) can't overwrite a newer one", ctx do
      %{order: order, worker: worker} = ctx
      milk = line(order, "Milk")

      {:ok, _} = Picking.update_item(order.id, worker, milk["line_id"],
        %{"status" => "found", "base_version" => milk["version"], "client_op_id" => "op-new"})

      assert {:error, {:stale, current}} =
               Picking.update_item(order.id, worker, milk["line_id"],
                 %{"status" => "out_of_stock", "base_version" => milk["version"], "client_op_id" => "op-old"})

      assert current["pick_status"] == "found"
    end

    test "only one line is 'being picked' at a time, and undo returns a line to pending", ctx do
      %{order: order, worker: worker} = ctx

      {:ok, order} = pick(order, worker, "Milk", %{"status" => "picking"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "picking"})
      assert line(order, "Milk")["pick_status"] == "pending"
      assert line(order, "Bread")["pick_status"] == "picking"

      {:ok, order} = pick(order, worker, "Bread", %{"status" => "found"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "pending"})
      assert line(order, "Bread")["pick_status"] == "pending"
      refute Map.has_key?(line(order, "Bread"), "quantity_picked")
    end

    test "only the shopper holding the order can pick", %{order: order} do
      assert pick(order, provider!("Other"), "Milk", %{"status" => "found"}) == {:error, :not_your_order}
    end
  end

  describe "unclaim/2" do
    test "resets the shopper's picks, keeps the order's checkout totals, and lets the customer cancel", ctx do
      %{order: order, worker: worker, customer: customer} = ctx
      {:ok, order} = pick(order, worker, "Milk", %{"status" => "found"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "out_of_stock"})
      refute Picking.can_cancel?(order)

      {:ok, order} = Picking.unclaim(order.id, worker)

      assert order.status == "confirmed"
      assert order.shopper_id == nil
      assert order.release_reason == "worker_unclaimed"
      assert Enum.all?(order.items_snapshot, &(&1["pick_status"] == "pending"))
      assert order.checkout_totals["total_amount"] == "13.16"
      assert Picking.shopper_state(order) == "finding"
      assert Picking.can_cancel?(order)

      # Repeating it is a no-op.
      assert {:ok, %Order{rev: rev}} = Picking.unclaim(order.id, worker)
      assert rev == order.rev

      # The next shopper starts clean, and the first-claim totals stay.
      next = provider!("Next")
      {:ok, reclaimed} = Picking.claim(order.id, next)
      assert reclaimed.checkout_totals == order.checkout_totals

      # A shopper with nothing picked yet doesn't block the customer's cancel.
      assert {:ok, %Order{status: "cancelled"}} = Picking.customer_cancel(order.id, customer)
    end
  end

  test "changes broadcast on picking:<id> after commit", %{order: order, worker: worker} do
    Picking.subscribe(order.id)
    {:ok, updated} = pick(order, worker, "Milk", %{"status" => "found"})
    rev = updated.rev
    assert_receive {:picking_event, %{kind: :item_updated, order: %Order{rev: ^rev}}}
  end

  describe "offers" do
    defp offered!(customer, ago_s, extra \\ %{}) do
      order = order!(customer, extra)
      at = DateTime.utc_now() |> DateTime.add(-ago_s, :second) |> DateTime.truncate(:second)
      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [last_offered_at: at])
      Repo.get!(Order, order.id)
    end

    test "a grocery offer: pay split, items with images, counts, and no street address", %{customer: customer} do
      store = Udo.CatalogFixtures.store!()
      milk = Udo.CatalogFixtures.product!(store, "Milk", "3.49")

      order =
        order!(customer, %{
          brand_id: store.id,
          brand_name: "Fresh Mart",
          tip: "2.00",
          delivery_address: %{"street" => "1 Main St", "city" => "Arlington", "latitude" => 38.88, "longitude" => -77.1},
          items_snapshot: [
            Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2, "product_id" => milk.product.id}),
            Udo.Picking.Items.new_line(%{
              "name" => "Bananas",
              "price" => "1.25",
              "qty" => 1,
              "image_url" => "https://img.test/bananas.png",
              "sold_by_weight" => true,
              "unit" => "lb"
            })
          ]
        })

      offer = Udo.Orders.offer(order)

      assert offer.offer_id == order.id
      assert offer.type == "grocery"
      assert offer.place_name == "Fresh Mart"
      assert offer.neighborhood == "Arlington"
      # Mock pay: $7.00 + $0.50 × 3 units, plus the real tip.
      assert {offer.base_pay, offer.tip, offer.pay_total} == {"8.50", "2.00", "10.50"}
      assert %{item_count: 2, unit_count: 3, store_name: "Fresh Mart", items: [milk_item, banana_item]} = offer.details
      # A line without an image takes the catalog's.
      assert milk_item == %{name: "Milk", qty: 2, image_url: "https://img.test/Milk.png", sold_by_weight: false, unit: nil}
      # By-weight lines carry the unit, so the photo badge reads "1 lb".
      assert %{image_url: "https://img.test/bananas.png", sold_by_weight: true, unit: "lb"} = banana_item
      refute inspect(offer) =~ "Main St"
    end

    test "a restaurant offer has its own details and no items", %{customer: customer} do
      brand = Udo.CatalogFixtures.store!(%{name: "Taco Spot", brand_type: "restaurant"})
      offer = Udo.Orders.offer(order!(customer, %{brand_id: brand.id, brand_name: "Taco Spot"}))

      assert offer.type == "restaurant"
      assert offer.details == %{restaurant_name: "Taco Spot", pickup_to_dropoff_mi: nil}
    end

    # The store's branch is at 38.9, -77.03 (mock_store!/1).
    defp located_offer(customer, delivery) do
      store = mock_store!("restaurant")
      Udo.Orders.offer(order!(customer, %{brand_id: store.id, brand_name: "Taco Spot", delivery_address: delivery}))
    end

    test "map pins: the store, and a rough customer spot with a half-mile distance", %{customer: customer} do
      offer = located_offer(customer, %{"street" => "1 Main St", "latitude" => 38.9137, "longitude" => -77.0444})

      assert offer.pickup == %{lat: 38.9, lng: -77.03}
      # Rounded to 2 decimals: a ~0.5 mi grid point, never the house.
      assert offer.dropoff == %{lat: 38.91, lng: -77.04}
      # ~1.2 mi exact → 1.0 shown.
      assert offer.distance == 1.0
      assert offer.details.pickup_to_dropoff_mi == 1.0
      refute offer.mock
    end

    test "a very short trip shows 0.5 mi, never 0", %{customer: customer} do
      offer = located_offer(customer, %{"latitude" => 38.903, "longitude" => -77.03})
      assert offer.distance == 0.5
    end

    test "a customer with no lat/lng: no distance and no customer pin, the store pin still shows", %{customer: customer} do
      offer = located_offer(customer, %{"street" => "1 Main St", "city" => "Arlington"})

      assert offer.distance == nil
      assert offer.dropoff == nil
      assert offer.details.pickup_to_dropoff_mi == nil
      assert offer.pickup == %{lat: 38.9, lng: -77.03}
    end

    test "a store with no located branch has no store pin and no distance", %{customer: customer} do
      store = Udo.CatalogFixtures.store!()
      offer = Udo.Orders.offer(order!(customer, %{brand_id: store.id, delivery_address: %{"latitude" => 38.9, "longitude" => -77.0}}))

      assert offer.pickup == nil
      assert offer.distance == nil
      assert offer.dropoff == %{lat: 38.9, lng: -77.0}
    end

    test "a mock order with no matching store says no_store (no crash)" do
      assert Udo.Orders.create_mock_order(tester!(), "grocery") == {:error, :no_store}
    end

    test "a mock order's customer pin is exact (it's a fake place)" do
      mock_store!("grocery")
      Udo.ZoneFixtures.stub_google()
      {:ok, order} = Udo.Orders.create_mock_order(tester!(), "grocery")
      offer = Udo.Orders.offer(order)

      assert offer.mock
      assert offer.dropoff == %{lat: 38.9 + 0.015, lng: -77.03 + 0.015}
      assert offer.pickup == %{lat: 38.9, lng: -77.03}
      # Road miles (saved like a checkout), exact to 0.1 mi.
      road = Udo.ZoneFixtures.road_miles({38.9, -77.03}, {38.9 + 0.015, -77.03 + 0.015})
      assert order.delivery_address["road_miles"] == road
      assert offer.distance == Float.round(road, 1)
    end

    test "unclaimed orders are re-offered after 2 minutes; claimed, recent or never-offered ones aren't", ctx do
      %{customer: customer} = ctx
      due = offered!(customer, 150)
      _recent = offered!(customer, 60)
      _never = order!(customer)
      # A second worker: the setup's worker is busy with its order (one at a time).
      {:ok, _} = Picking.claim(offered!(customer, 150).id, provider!("Second"))

      Udo.Orders.subscribe_offers()
      now = DateTime.utc_now()
      assert Udo.Orders.resend_offers(now) == 1

      due_id = due.id
      assert_receive {:offer, %{offer_id: ^due_id}}
      assert DateTime.diff(Repo.get!(Order, due.id).last_offered_at, now) in -1..1
      # Just re-sent: not again until 2 more minutes pass.
      assert Udo.Orders.resend_offers(now) == 0
    end

    test "mock orders are not re-offered (offered once only)", %{customer: customer} do
      mock_store!("grocery")
      Udo.ZoneFixtures.stub_google()
      {:ok, mock} = Udo.Orders.create_mock_order(tester!(), "grocery")
      old = DateTime.utc_now() |> DateTime.add(-150, :second) |> DateTime.truncate(:second)
      Repo.update_all(from(o in Order, where: o.id == ^mock.id), set: [last_offered_at: old])
      real = offered!(customer, 150)

      Udo.Orders.subscribe_offers()
      assert Udo.Orders.resend_offers(DateTime.utc_now()) == 1

      real_id = real.id
      mock_id = mock.id
      assert_receive {:offer, %{offer_id: ^real_id}}
      refute_received {:offer, %{offer_id: ^mock_id}}
    end

    test "a taken or cancelled offer can't be loaded", ctx do
      %{customer: customer, order: claimed} = ctx
      open = order!(customer)

      assert {:ok, %{offer_id: id}} = Udo.Orders.get_offer(open.id)
      assert id == open.id
      assert Udo.Orders.get_offer(claimed.id) == {:error, :offer_taken}
      assert Udo.Orders.get_offer("nope") == {:error, :not_found}
    end
  end

  describe "declines (✕) and admin re-send" do
    defp online_provider!(name) do
      provider = provider!(name)
      :ok = Udo.Orders.set_online(provider.id, true)
      provider
    end

    # Moves a decline back in time.
    defp age_decline!(order_id, worker_id, seconds) do
      at = NaiveDateTime.utc_now() |> NaiveDateTime.add(-seconds, :second) |> NaiveDateTime.truncate(:second)

      from(d in "offer_declines",
        where: d.order_id == type(^order_id, :binary_id) and d.worker_id == type(^worker_id, :binary_id)
      )
      |> Repo.update_all(set: [declined_at: at])
    end

    defp declines_count, do: Repo.aggregate(from(d in "offer_declines"), :count)

    test "a decline counts for 15 minutes; going offline or the sweeper clears it", %{customer: customer} do
      ana = online_provider!("Ana")
      order = order!(customer)

      :ok = Udo.Orders.decline_offer(order.id, ana)
      assert Udo.Orders.declined?(order.id, ana.id)
      refute Udo.Orders.declined?(order.id, provider!("Bea").id)
      # Declining again only moves the time: one row per order + worker.
      :ok = Udo.Orders.decline_offer(order.id, ana)
      assert declines_count() == 1

      age_decline!(order.id, ana.id, 16 * 60)
      refute Udo.Orders.declined?(order.id, ana.id)

      :ok = Udo.Orders.decline_offer(order.id, ana)
      :ok = Udo.Orders.set_online(ana.id, false)
      refute Udo.Orders.declined?(order.id, ana.id)
      assert declines_count() == 0

      :ok = Udo.Orders.decline_offer(order.id, ana)
      age_decline!(order.id, ana.id, 25 * 60 * 60)
      assert Udo.Orders.prune_declines() == 1
      assert declines_count() == 0

      # An unknown or bad id is quiet.
      assert Udo.Orders.decline_offer(Ecto.UUID.generate(), ana) == :ok
      assert Udo.Orders.decline_offer("nope", ana) == :ok
    end

    test "a declined offer leaves that worker's join list and push list", %{customer: customer} do
      ana = online_provider!("Ana")
      bea = online_provider!("Bea")
      order = offered!(customer, 30)

      for p <- [ana, bea] do
        {:ok, _} = Udo.Devices.register(p, Udo.Accounts.generate_user_session_token(p), "token-#{p.id}", "ios", "pro")
      end

      :ok = Udo.Orders.decline_offer(order.id, ana)

      assert Enum.map(Udo.Orders.open_offers_for(bea.id), & &1.offer_id) == [order.id]
      assert Udo.Orders.open_offers_for(ana.id) == []

      tokens = Udo.Devices.provider_pro_devices(online_only: true, declined_order: order.id) |> Enum.map(& &1.token)
      assert "token-#{bea.id}" in tokens
      refute "token-#{ana.id}" in tokens
    end

    test "re-send all: open real orders go out again live with declines cleared; mocks stay out", %{customer: customer} do
      ana = online_provider!("Ana")
      first = offered!(customer, 30)
      second = offered!(customer, 30)
      mock_store!("grocery")
      Udo.ZoneFixtures.stub_google()
      {:ok, mock} = Udo.Orders.create_mock_order(tester!(), "grocery")
      :ok = Udo.Orders.decline_offer(first.id, ana)

      Udo.Orders.subscribe_offers()
      assert Udo.Orders.open_offer_counts() == %{orders: 2, drivers: 1}
      assert Udo.Orders.resend_all_open() == {:ok, 2}

      {first_id, second_id, mock_id} = {first.id, second.id, mock.id}
      assert_receive {:offer, %{offer_id: ^first_id}}
      assert_receive {:offer, %{offer_id: ^second_id}}
      refute_received {:offer, %{offer_id: ^mock_id}}
      refute Udo.Orders.declined?(first.id, ana.id)
    end

    test "re-send one order clears only its declines", %{customer: customer, order: claimed} do
      ana = online_provider!("Ana")
      first = offered!(customer, 30)
      other = offered!(customer, 30)
      :ok = Udo.Orders.decline_offer(first.id, ana)
      :ok = Udo.Orders.decline_offer(other.id, ana)

      Udo.Orders.subscribe_offers()
      assert Udo.Orders.resend_open(first.id) == :ok
      first_id = first.id
      assert_receive {:offer, %{offer_id: ^first_id}}
      refute Udo.Orders.declined?(first.id, ana.id)
      assert Udo.Orders.declined?(other.id, ana.id)

      # A taken order isn't re-sent.
      assert Udo.Orders.resend_open(claimed.id) == {:error, :offer_taken}
    end

    test "the admin's red 'No driver' tag: open real orders after 10 minutes, never mocks", ctx do
      %{customer: customer, order: claimed} = ctx
      now = DateTime.utc_now()
      waiting = order!(customer)
      placed = fn order, minutes_ago -> %{order | inserted_at: DateTime.to_naive(DateTime.add(now, -minutes_ago * 60, :second))} end

      assert Udo.Orders.no_driver_minutes(placed.(waiting, 14), now) == 14
      assert Udo.Orders.no_driver_minutes(placed.(waiting, 9), now) == nil
      assert Udo.Orders.no_driver_minutes(placed.(claimed, 30), now) == nil

      mock_store!("grocery")
      Udo.ZoneFixtures.stub_google()
      {:ok, mock} = Udo.Orders.create_mock_order(tester!(), "grocery")
      assert Udo.Orders.no_driver_minutes(placed.(mock, 30), now) == nil
    end
  end

  describe "offer route lines" do
    setup %{worker: worker} do
      Udo.ZoneFixtures.stub_google()
      :ok = Udo.Orders.set_online(worker.id, true)
      :ok
    end

    # Store branch at 38.9, -77.03 (mock_store!/1); customer at a real house spot.
    defp route_order(customer) do
      store = mock_store!("restaurant")
      order!(customer, %{brand_id: store.id, delivery_address: %{"latitude" => 38.9137, "longitude" => -77.0444}})
    end

    defp routes_asked do
      for {:google_called, "routes", params} <- flush(), do: params
    end

    defp flush do
      receive do
        msg -> [msg | flush()]
      after
        0 -> []
      end
    end

    test "both lines with the phone's spot; the customer line ends at the rough spot, not the house", ctx do
      order = route_order(ctx.customer)

      assert {:ok, %{driver_to_store: line, store_to_customer: line2}} =
               Udo.Orders.offer_route(order.id, ctx.worker, {38.95, -77.0})

      assert is_binary(line) and is_binary(line2)
      to_customer = Enum.find(routes_asked(), &(&1["origin"]["location"]["latLng"]["latitude"] == 38.9))
      # Same spot as the offer's house pin.
      assert to_customer["destination"]["location"]["latLng"] == %{"latitude" => 38.91, "longitude" => -77.04}
      assert Udo.Orders.offer(order).dropoff == %{lat: 38.91, lng: -77.04}
    end

    test "no phone spot: only the store → customer line", ctx do
      order = route_order(ctx.customer)
      assert {:ok, %{driver_to_store: nil, store_to_customer: line}} = Udo.Orders.offer_route(order.id, ctx.worker, nil)
      assert is_binary(line)
    end

    test "the store → customer line is looked up once per offer, for every worker", ctx do
      order = route_order(ctx.customer)
      other = provider!("Omar")
      :ok = Udo.Orders.set_online(other.id, true)

      {:ok, first} = Udo.Orders.offer_route(order.id, ctx.worker, nil)
      {:ok, second} = Udo.Orders.offer_route(order.id, other, nil)

      assert first.store_to_customer == second.store_to_customer
      assert length(routes_asked()) == 1
    end

    test "Google failing or timing out gives no line, not an error", ctx do
      Udo.ZoneFixtures.stub_google(%{"routes" => fn _ -> :timeout end})
      order = route_order(ctx.customer)

      assert {:ok, %{driver_to_store: nil, driver_to_store_mi: nil, store_to_customer: nil}} =
               Udo.Orders.offer_route(order.id, ctx.worker, {38.95, -77.0})
    end

    test "3 calls per offer per worker, then rate limited", ctx do
      order = route_order(ctx.customer)
      for _ <- 1..3, do: assert({:ok, _} = Udo.Orders.offer_route(order.id, ctx.worker, nil))
      assert Udo.Orders.offer_route(order.id, ctx.worker, nil) == {:error, :rate_limited}
    end

    test "entries older than an hour are dropped on the next write", ctx do
      order = route_order(ctx.customer)
      old = {{:calls, "old-order", "old-worker"}, System.system_time(:second) - 3601, 1}
      :ets.insert(:offer_routes, old)

      {:ok, _} = Udo.Orders.offer_route(order.id, ctx.worker, nil)
      assert :ets.lookup(:offer_routes, {:calls, "old-order", "old-worker"}) == []
    end

    test "offline workers, non-testers on a mock, and taken offers are refused", ctx do
      order = route_order(ctx.customer)
      :ok = Udo.Orders.set_online(ctx.worker.id, false)
      assert Udo.Orders.offer_route(order.id, ctx.worker, nil) == {:error, :not_online}

      :ok = Udo.Orders.set_online(ctx.worker.id, true)
      mock_store!("grocery")
      {:ok, mock} = Udo.Orders.create_mock_order(tester!(), "grocery")
      assert Udo.Orders.offer_route(mock.id, ctx.worker, nil) == {:error, :not_found}

      other = provider!("Omar")
      :ok = Udo.Orders.set_online(other.id, true)
      assert Udo.Orders.offer_route(ctx.order.id, other, nil) == {:error, :offer_taken}
    end

    test "the driver who took it: only their road line to the store", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)
      routes_asked()

      assert {:ok, %{driver_to_store: line, driver_to_store_mi: miles, store_to_customer: nil}} =
               Udo.Orders.offer_route(order.id, driver, {38.95, -77.0})

      assert is_binary(line) and is_number(miles)
      assert [asked] = routes_asked()
      assert asked["destination"]["location"]["latLng"] == %{"latitude" => 38.9, "longitude" => -77.03}
    end

    test "the driver who took it, no phone spot: no line, no error", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)

      assert {:ok, %{driver_to_store: nil, driver_to_store_mi: nil, store_to_customer: nil}} =
               Udo.Orders.offer_route(order.id, driver, nil)
    end

    test "the driver who took it gets 10 Google lookups per order; asks with no phone spot don't count", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)

      for _ <- 1..5, do: assert({:ok, _} = Udo.Orders.offer_route(order.id, driver, nil))
      for _ <- 1..10, do: assert({:ok, _} = Udo.Orders.offer_route(order.id, driver, {38.95, -77.0}))
      assert Udo.Orders.offer_route(order.id, driver, {38.95, -77.0}) == {:error, :rate_limited}
    end

    test "once picked: the driver's road line to the real delivery spot, not the store", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)
      order |> Ecto.Changeset.change(status: "picked") |> Udo.Repo.update!()
      routes_asked()

      assert {:ok, %{driver_to_customer: line, driver_to_customer_mi: miles, driver_to_store: nil, store_to_customer: nil}} =
               Udo.Orders.offer_route(order.id, driver, {38.95, -77.0})

      assert is_binary(line) and is_number(miles)
      assert [asked] = routes_asked()
      # The house itself (the driver may see the address from picked on), not the rough offer spot.
      assert asked["destination"]["location"]["latLng"] == %{"latitude" => 38.9137, "longitude" => -77.0444}
    end

    test "while picking there is no line to the customer", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)

      assert {:ok, %{driver_to_customer: nil, driver_to_customer_mi: nil}} =
               Udo.Orders.offer_route(order.id, driver, {38.95, -77.0})
    end

    test "using up the trip to the store doesn't use up the delivery line", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)
      for _ <- 1..10, do: assert({:ok, _} = Udo.Orders.offer_route(order.id, driver, {38.95, -77.0}))
      assert Udo.Orders.offer_route(order.id, driver, {38.95, -77.0}) == {:error, :rate_limited}

      order |> Ecto.Changeset.change(status: "in_transit") |> Udo.Repo.update!()
      assert {:ok, %{driver_to_customer: line}} = Udo.Orders.offer_route(order.id, driver, {38.95, -77.0})
      assert is_binary(line)
    end

    test "once picked, no phone spot: no line, no error", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)
      order |> Ecto.Changeset.change(status: "picked") |> Udo.Repo.update!()

      assert {:ok, %{driver_to_customer: nil}} = Udo.Orders.offer_route(order.id, driver, nil)
    end

    test "the driver who took it gets nothing once the order is over", ctx do
      driver = provider!("Dana")
      {:ok, order} = Picking.claim(route_order(ctx.customer).id, driver)

      for status <- ~w(delivered cancelled) do
        order |> Ecto.Changeset.change(status: status) |> Udo.Repo.update!()
        assert Udo.Orders.offer_route(order.id, driver, {38.95, -77.0}) == {:error, :offer_taken}
      end

      assert routes_asked() == []
    end
  end
end
