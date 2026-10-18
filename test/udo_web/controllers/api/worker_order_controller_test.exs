defmodule UdoWeb.Api.WorkerOrderControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  setup %{conn: conn} do
    customer = user!()
    worker = provider!("Maria")
    order = order!(customer)
    {:ok, conn: conn, customer: customer, worker: worker, order: order}
  end

  test "customers can't use worker endpoints", %{conn: conn, customer: customer} do
    assert %{"error" => "providers_only"} =
             conn |> authed(customer) |> get(~p"/api/v1/worker/orders") |> json_response(403)
  end

  test "available orders are previews without customer details; claimed ones move to 'mine'", ctx do
    %{conn: conn, worker: worker, order: order} = ctx

    %{"data" => [preview]} = conn |> authed(worker) |> get(~p"/api/v1/worker/orders") |> json_response(200)
    assert preview["id"] == order.id
    refute Map.has_key?(preview, "customer")
    refute Map.has_key?(preview, "delivery_address")
    assert length(preview["items"]) == 3

    %{"data" => claimed} =
      conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/claim") |> json_response(200)

    assert claimed["status"] == "picking"
    assert claimed["customer"]["first_name"] == nil
    # The address only shows once picking is done.
    assert claimed["delivery_address"] == nil

    assert %{"data" => []} = conn |> authed(worker) |> get(~p"/api/v1/worker/orders") |> json_response(200)
    assert %{"data" => [_]} = conn |> authed(worker) |> get(~p"/api/v1/worker/orders?scope=mine") |> json_response(200)

    # Another provider can no longer see it.
    other = provider!("Other")
    conn |> authed(other) |> get(~p"/api/v1/worker/orders/#{order.id}") |> json_response(404)
    assert %{"error" => "claimed_by_other"} =
             conn |> authed(other) |> post(~p"/api/v1/worker/orders/#{order.id}/claim") |> json_response(409)
  end

  test "✕ on an offer: 204, and the decline is saved; an unknown id is a quiet 204", ctx do
    %{conn: conn, worker: worker, order: order} = ctx

    assert conn |> authed(worker) |> post(~p"/api/v1/worker/offers/#{order.id}/decline") |> response(204)
    assert Udo.Orders.declined?(order.id, worker.id)
    assert conn |> authed(worker) |> post(~p"/api/v1/worker/offers/#{Ecto.UUID.generate()}/decline") |> response(204)
  end

  test "a worker with an active order gets 409 busy on a second claim", ctx do
    %{conn: conn, customer: customer, worker: worker, order: order} = ctx
    {:ok, _} = Udo.Picking.claim(order.id, worker)
    next = order!(customer)

    assert %{"error" => "busy"} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{next.id}/claim") |> json_response(409)
  end

  test "picking an item answers with the whole order; a stale write gets 409 and the current order", ctx do
    %{conn: conn, worker: worker, order: order} = ctx
    conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/claim") |> json_response(200)
    milk = line(order, "Milk")

    %{"data" => data} =
      conn
      |> authed(worker)
      |> patch(~p"/api/v1/worker/orders/#{order.id}/items/#{milk["line_id"]}", %{
        "status" => "found",
        "quantity_picked" => 1,
        "base_version" => 0,
        "client_op_id" => "a"
      })
      |> json_response(200)

    picked = Enum.find(data["items"], &(&1["name"] == "Milk"))
    assert picked["pick_status"] == "short"
    assert picked["version"] == 1
    assert is_binary(data["estimated_total"])

    body =
      conn
      |> authed(worker)
      |> patch(~p"/api/v1/worker/orders/#{order.id}/items/#{milk["line_id"]}", %{
        "status" => "out_of_stock",
        "base_version" => 0,
        "client_op_id" => "b"
      })
      |> json_response(409)

    assert body["error"] == "stale"
    assert Enum.find(body["data"]["items"], &(&1["name"] == "Milk"))["pick_status"] == "short"
  end

  test "a bad weight is a 422 with a reason the app can show", ctx do
    %{conn: conn, worker: worker, order: order} = ctx
    conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/claim") |> json_response(200)
    bananas = line(order, "Bananas")

    assert %{"error" => "weight_out_of_range"} =
             conn
             |> authed(worker)
             |> patch(~p"/api/v1/worker/orders/#{order.id}/items/#{bananas["line_id"]}", %{"status" => "found", "weight" => "40"})
             |> json_response(422)
  end

  describe "finishing and delivery" do
    test "complete is refused with the unfinished lines; then picked, on the way, delivered", ctx do
      %{conn: conn, worker: worker, order: order} = ctx
      {:ok, order} = Udo.Picking.claim(order.id, worker)

      body = conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/complete") |> json_response(409)
      assert %{"error" => "unfinished", "line_ids" => ids, "data" => %{"status" => "picking"}} = body
      assert length(ids) == 3

      order =
        Enum.reduce(order.items_snapshot, order, fn item, acc ->
          line = line(acc, item["name"])
          extra = if line["sold_by_weight"], do: %{"weight" => "2"}, else: %{}
          params = Map.merge(%{"status" => "found", "base_version" => line["version"]}, extra)
          {:ok, acc} = Udo.Picking.update_item(acc.id, worker, line["line_id"], params)
          acc
        end)

      %{"data" => picked} =
        conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/complete") |> json_response(200)

      assert picked["status"] == "picked"
      # Now the shopper needs the address.
      assert picked["delivery_address"]["street"] == "1 Main St"

      %{"data" => %{"status" => "in_transit"}} =
        conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/start_delivery") |> json_response(200)

      %{"data" => %{"status" => "completed", "chat" => %{"state" => "read_only"}}} =
        conn |> authed(worker) |> post(~p"/api/v1/worker/orders/#{order.id}/deliver") |> json_response(200)
    end

    test "deliver with proof: photo required, then saved and returned", ctx do
      %{conn: conn, worker: worker, order: order} = ctx
      {:ok, order} = Udo.Picking.claim(order.id, worker)

      order =
        Enum.reduce(order.items_snapshot, order, fn item, acc ->
          line = line(acc, item["name"])
          extra = if line["sold_by_weight"], do: %{"weight" => "2"}, else: %{}
          params = Map.merge(%{"status" => "found", "base_version" => line["version"]}, extra)
          {:ok, acc} = Udo.Picking.update_item(acc.id, worker, line["line_id"], params)
          acc
        end)

      {:ok, _} = Udo.Picking.complete(order.id, worker)
      {:ok, _} = Udo.Picking.start_delivery(order.id, worker)
      path = ~p"/api/v1/worker/orders/#{order.id}/deliver"

      assert %{"error" => "photo_required", "data" => %{"status" => "in_transit"}} =
               conn |> authed(worker) |> post(path, %{"proof" => true}) |> json_response(422)

      %{"data" => delivered} =
        conn
        |> authed(worker)
        |> post(path, %{
          "proof" => true,
          "photo_url" => "https://r2.test/Deliveries/delivery_1.jpeg",
          "note" => "By the door"
        })
        |> json_response(200)

      assert delivered["status"] == "completed"
      assert delivered["delivery_photo_url"] == "https://r2.test/Deliveries/delivery_1.jpeg"
      assert delivered["delivery_proof_note"] == "By the door"
      refute Map.has_key?(delivered, "delivery_no_photo_reason")
    end
  end

  describe "customer cancel" do
    test "allowed before anything is in the cart, then refused with where to go", ctx do
      %{conn: conn, customer: customer, worker: worker, order: order} = ctx

      %{"data" => cancelled} =
        conn |> authed(customer) |> post(~p"/api/v1/orders/#{order.id}/cancel") |> json_response(200)

      assert cancelled["status"] == "cancelled"

      other = order!(customer)
      {:ok, other} = Udo.Picking.claim(other.id, worker)
      milk = line(other, "Milk")
      {:ok, _} = Udo.Picking.update_item(other.id, worker, milk["line_id"], %{"status" => "found", "base_version" => milk["version"]})

      assert %{"error" => "cannot_cancel", "cancel_route" => "message_shopper"} =
               conn |> authed(customer) |> post(~p"/api/v1/orders/#{other.id}/cancel") |> json_response(409)

      assert %{"error" => "not_found"} =
               conn |> authed(user!()) |> post(~p"/api/v1/orders/#{other.id}/cancel") |> json_response(404)
    end
  end

  describe "offers" do
    test "the Online switch is saved on the server; logout turns it off", %{conn: conn, worker: worker} do
      assert %{"is_online" => false} = conn |> authed(worker) |> get(~p"/api/v1/worker/online") |> json_response(200)

      assert %{"is_online" => true} =
               conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(200)

      assert %{"is_online" => true} = conn |> authed(worker) |> get(~p"/api/v1/worker/online") |> json_response(200)
      assert conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: "yes"}) |> json_response(422)

      conn |> authed(worker) |> post(~p"/api/auth/logout") |> json_response(200)
      refute Udo.Orders.online?(worker.id)
    end

    test "an offer loads by id until someone takes it", %{conn: conn, worker: worker, order: order} do
      assert %{"data" => %{"offer_id" => id, "type" => "grocery", "pay_total" => _}} =
               conn |> authed(worker) |> get(~p"/api/v1/worker/offers/#{order.id}") |> json_response(200)

      assert id == order.id

      {:ok, _} = Udo.Picking.claim(order.id, provider!("Ana"))

      assert %{"error" => "offer_taken"} =
               conn |> authed(worker) |> get(~p"/api/v1/worker/offers/#{order.id}") |> json_response(409)
    end
  end

  describe "mock orders (FIX: temporary, testers only)" do
    import Ecto.Query
    alias Udo.Orders.Order
    alias Udo.Repo

    setup do
      # Mock orders look up real road miles.
      Udo.ZoneFixtures.stub_google()
      {:ok, tester: tester!(), grocery: mock_store!("grocery")}
    end

    test "a tester creates a mock grocery order: real products, no card hold, offered as mock", ctx do
      %{conn: conn, tester: tester, grocery: store} = ctx
      Udo.Orders.subscribe_offers()

      assert %{"data" => %{"mock" => true, "type" => "grocery", "offer_id" => id, "details" => %{"items" => items}}} =
               conn |> authed(tester) |> post(~p"/api/v1/worker/mock_order", %{type: "grocery"}) |> json_response(200)

      assert length(items) == 2
      assert Enum.all?(items, &String.starts_with?(&1["image_url"], "https://img.test/"))
      assert_receive {:offer, %{offer_id: ^id, mock: true}}

      order = Repo.get!(Order, id)
      assert order.brand_id == store.id
      assert order.delivery_notes == "[MOCK ORDER]"
      assert is_nil(order.payment_intent_id)
      assert order.user_id == tester.id
      assert Udo.Orders.mock_order?(order)
    end

    test "a mock order saves real road miles: the offer shows and pays them", ctx do
      %{conn: conn, tester: tester} = ctx

      assert %{"data" => %{"offer_id" => id, "distance" => distance}} =
               conn |> authed(tester) |> post(~p"/api/v1/worker/mock_order", %{type: "grocery"}) |> json_response(200)

      %{"latitude" => lat, "longitude" => lng, "road_miles" => road} = Repo.get!(Order, id).delivery_address
      assert road == Udo.ZoneFixtures.road_miles({38.9, -77.03}, {lat, lng})
      assert distance == Float.round(road, 1)
    end

    test "a mock restaurant order has the restaurant card; a second tap within 5 seconds is refused", ctx do
      %{conn: conn, tester: tester} = ctx
      mock_store!("restaurant")

      assert %{"data" => %{"type" => "restaurant", "mock" => true}} =
               conn |> authed(tester) |> post(~p"/api/v1/worker/mock_order", %{type: "restaurant"}) |> json_response(200)

      assert %{"error" => "too_soon"} =
               conn |> authed(tester) |> post(~p"/api/v1/worker/mock_order", %{type: "grocery"}) |> json_response(429)

      assert %{"error" => "invalid_type"} =
               conn |> authed(tester) |> post(~p"/api/v1/worker/mock_order", %{type: "dog_walk"}) |> json_response(422)
    end

    test "a regular worker, or an admin without the Tester role, can't use or see mock orders", ctx do
      %{conn: conn, tester: tester, worker: worker} = ctx
      admin = admin!()
      Repo.update_all(from(p in "profiles", where: p.id == type(^admin.id, :binary_id)), set: [is_provider: true])
      {:ok, mock} = Udo.Orders.create_mock_order(tester, "grocery")

      for user <- [worker, admin] do
        assert %{"error" => "testers_only"} =
                 conn |> authed(user) |> post(~p"/api/v1/worker/mock_order", %{type: "grocery"}) |> json_response(403)

        assert conn |> authed(user) |> delete(~p"/api/v1/worker/mock_orders") |> json_response(403)

        %{"data" => available} = conn |> authed(user) |> get(~p"/api/v1/worker/orders") |> json_response(200)
        refute Enum.any?(available, &(&1["id"] == mock.id))
      end

      %{"data" => available} = conn |> authed(tester) |> get(~p"/api/v1/worker/orders") |> json_response(200)
      assert Enum.any?(available, &(&1["id"] == mock.id))
    end

    test "the marker alone isn't a mock: a real paid order, or an old one from a non-tester", ctx do
      %{customer: customer, tester: tester} = ctx

      paid =
        order!(customer, %{delivery_notes: "[MOCK ORDER]"})
        |> Ecto.Changeset.change(payment_intent_id: "pi_real", payment_status: "authorized")
        |> Repo.update!()

      old = order!(customer, %{delivery_notes: "[MOCK ORDER]"})
      refute Udo.Orders.mock_order?(paid)
      refute Udo.Orders.mock_order?(old)

      {:ok, mock} = Udo.Orders.create_mock_order(tester, "grocery")
      {:ok, _claimed} = Udo.Picking.claim(mock.id, tester)

      assert {:ok, 1} = Udo.Orders.delete_mock_orders()
      refute Repo.get(Order, mock.id)
      assert Repo.get(Order, paid.id)
      assert Repo.get(Order, old.id)
    end

    test "a tester can shop their own mock order to the end, and no card is ever touched", ctx do
      %{tester: tester} = ctx

      touched = "a mock order touched the card"
      Mox.stub(Udo.PaymentsMock, :retrieve_intent, fn _ -> flunk(touched) end)
      Mox.stub(Udo.PaymentsMock, :cancel_intent, fn _, _ -> flunk(touched) end)
      Mox.stub(Udo.PaymentsMock, :capture_intent, fn _, _, _ -> flunk(touched) end)
      Mox.stub(Udo.PaymentsMock, :refund, fn _, _, _, _ -> flunk(touched) end)

      {:ok, mock} = Udo.Orders.create_mock_order(tester, "grocery")
      {:ok, order} = Udo.Picking.claim(mock.id, tester)

      order =
        Enum.reduce(order.items_snapshot, order, fn item, order ->
          item = Enum.find(order.items_snapshot, &(&1["line_id"] == item["line_id"]))
          {:ok, order} = Udo.Picking.update_item(order.id, tester, item["line_id"], %{"status" => "found", "base_version" => item["version"]})
          order
        end)

      assert {:ok, done} = Udo.Picking.complete(order.id, tester)
      assert done.status == "picked"
      assert done.payment_status == "unpaid"
    end

    test "the tester flag is in the profile reply", %{conn: conn, tester: tester, worker: worker} do
      assert %{"data" => %{"is_tester" => true}} = conn |> authed(tester) |> get(~p"/api/v1/me") |> json_response(200)
      assert %{"data" => %{"is_tester" => false}} = conn |> authed(worker) |> get(~p"/api/v1/me") |> json_response(200)
    end
  end

  describe "offer route" do
    test "road lines for an open offer; the 4th call is 429", %{conn: conn, customer: customer, worker: worker} do
      Udo.ZoneFixtures.stub_google()
      :ok = Udo.Orders.set_online(worker.id, true)
      store = mock_store!("restaurant")
      order = order!(customer, %{brand_id: store.id, delivery_address: %{"latitude" => 38.92, "longitude" => -77.04}})
      path = ~p"/api/v1/worker/offers/#{order.id}/route"

      assert %{"data" => %{"driver_to_store" => a, "driver_to_store_mi" => miles, "store_to_customer" => b}} =
               conn |> authed(worker) |> post(path, %{lat: 38.95, lng: -77.0}) |> json_response(200)

      assert is_binary(a) and is_binary(b)
      assert miles == Float.round(Udo.ZoneFixtures.road_miles({38.95, -77.0}, {38.9, -77.03}), 1)

      # No phone spot: no driver line and no driver miles.
      assert %{"data" => %{"driver_to_store" => nil, "driver_to_store_mi" => nil}} =
               conn |> authed(worker) |> post(path, %{}) |> json_response(200)

      conn |> authed(worker) |> post(path, %{}) |> json_response(200)
      assert %{"error" => "rate_limited"} = conn |> authed(worker) |> post(path, %{}) |> json_response(429)
    end
  end

  describe "going online links a driver card scan" do
    test "a provider who scanned a restaurant's card is linked to it when they go online", %{conn: conn} do
      owner = user!()
      digits = "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))
      driver = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> digits})
      Repo.insert!(%Udo.Admin.AdminProfile{id: driver.id, is_provider: true})

      Repo.insert!(%Udo.Lead{source: "driver_ref", kind: "driver", name: "Sam", phone: digits, data: %{"ref_code" => owner.referral_code}})

      assert %{"is_online" => true} =
               conn |> authed(driver) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(200)

      assert Repo.get_by(Udo.Referrals.Referral, referred_id: driver.id).referrer_id == owner.id
    end
  end
end
