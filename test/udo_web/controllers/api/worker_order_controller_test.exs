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
end
