defmodule UdoWeb.Api.OrderReorderTest do
  use UdoWeb.ConnCase, async: true

  import Udo.CatalogFixtures
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures, only: [order!: 2]

  alias Udo.Picking.Items

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  defp past_order!(user, store, lines, status \\ "completed"),
    do: order!(user, %{brand_id: store.id, brand_name: store.name, status: status, items_snapshot: lines})

  setup do
    store = store!()
    milk = product!(store, "Milk", "3.79", description: "1 gal")
    milk_line = Items.new_line(%{"product_id" => milk.product.id, "name" => "Milk", "price" => "3.49", "qty" => 2})
    {:ok, user: user!(), store: store, milk: milk, milk_line: milk_line}
  end

  describe "POST /orders/:id/reorder" do
    test "returns the cart lines and what changed, saving nothing", ctx do
      %{conn: conn, user: user, store: store, milk: milk, milk_line: milk_line} = ctx
      gone = Items.new_line(%{"product_id" => "gone", "name" => "Eggs", "price" => "4.00", "qty" => 1})
      order = past_order!(user, store, [milk_line, gone])

      body = conn |> authed(user) |> post(~p"/api/v1/orders/#{order.id}/reorder") |> json_response(200)

      assert body["brand_id"] == store.id
      assert body["brand_name"] == "Fresh Mart"

      assert [item] = body["items"]
      assert item["productId"] == milk.product.id
      assert item["itemId"] == milk.shelf.id
      assert item["price"] == "3.79"
      assert item["quantity"] == 2
      assert item["description"] == "1 gal"

      assert body["skipped"] == [%{"name" => "Eggs", "reason" => "unavailable"}]
      assert body["repriced"] == [%{"name" => "Milk", "old_price" => "3.49", "new_price" => "3.79"}]
      assert body["messages"] == ["Eggs is no longer available.", "The price changed for 1 item."]

      # The apps keep their cart on the device: nothing is written on the server.
      assert Udo.Carts.get_cart(user.id, store.id) == nil
    end

    test "errors carry a message to show", ctx do
      %{conn: conn, user: user, store: store, milk_line: milk_line} = ctx

      open = past_order!(user, store, [milk_line], "picking")
      assert %{"error" => "not_reorderable", "message" => "This order can't be ordered again yet."} =
               conn |> authed(user) |> post(~p"/api/v1/orders/#{open.id}/reorder") |> json_response(422)

      closed = store!(%{accept_online_orders: false})
      order = past_order!(user, closed, [milk_line])
      assert %{"error" => "store_unavailable"} =
               conn |> authed(user) |> post(~p"/api/v1/orders/#{order.id}/reorder") |> json_response(409)

      nothing = past_order!(user, store, [Items.new_line(%{"product_id" => "gone", "name" => "Eggs", "price" => "4", "qty" => 1})])
      assert %{"error" => "nothing_available"} =
               conn |> authed(user) |> post(~p"/api/v1/orders/#{nothing.id}/reorder") |> json_response(422)
    end
  end

  describe "ownership" do
    test "another customer's order is a 404 everywhere, and nothing changes", ctx do
      %{conn: conn, user: user, store: store, milk_line: milk_line} = ctx
      order = past_order!(user, store, [milk_line])
      other = user!()
      {:ok, _} = Udo.Carts.add_item(other.id, store.id, %{brand_id: store.id, name: "Bread", description: "", price: "1"})

      assert %{"error" => "not_found"} =
               conn |> authed(other) |> post(~p"/api/v1/orders/#{order.id}/reorder") |> json_response(404)

      assert conn |> authed(other) |> get(~p"/api/v1/orders/#{order.id}") |> json_response(404)
      assert %{"data" => []} = conn |> authed(other) |> get(~p"/api/v1/orders") |> json_response(200)

      assert Udo.Carts.get_cart(user.id, store.id) == nil
      assert [%{name: "Bread", quantity: 1}] = Udo.Carts.get_cart(other.id, store.id).items
    end
  end

  describe "GET /orders" do
    test "pages newest first with a cursor; no params gives the newest 50", ctx do
      %{conn: conn, user: user, store: store, milk_line: milk_line} = ctx

      orders =
        for i <- 1..5 do
          order = past_order!(user, store, [milk_line])
          at = NaiveDateTime.add(~N[2026-10-01 12:00:00], i, :minute)
          Udo.Repo.update!(Ecto.Changeset.change(order, inserted_at: at))
        end

      newest_first = orders |> Enum.reverse() |> Enum.map(& &1.id)

      page1 = conn |> authed(user) |> get(~p"/api/v1/orders?limit=2") |> json_response(200)
      assert Enum.map(page1["data"], & &1["id"]) == Enum.take(newest_first, 2)

      page2 = conn |> authed(user) |> get(~p"/api/v1/orders?limit=2&before=#{page1["next_cursor"]}") |> json_response(200)
      page3 = conn |> authed(user) |> get(~p"/api/v1/orders?limit=2&before=#{page2["next_cursor"]}") |> json_response(200)
      assert Enum.map(page2["data"] ++ page3["data"], & &1["id"]) == Enum.drop(newest_first, 2)
      assert page3["next_cursor"] == nil

      all = conn |> authed(user) |> get(~p"/api/v1/orders") |> json_response(200)
      assert length(all["data"]) == 5
      assert all["next_cursor"] == nil

      assert conn |> authed(user) |> get(~p"/api/v1/orders?before=garbage") |> json_response(400)
    end

    test "can_reorder: finished grocery orders only", ctx do
      %{conn: conn, user: user, store: store, milk_line: milk_line} = ctx
      done = past_order!(user, store, [milk_line])
      open = past_order!(user, store, [milk_line], "picking")
      restaurant = store!(%{brand_type: "restaurant"})
      food = past_order!(user, restaurant, [milk_line])

      flags =
        conn |> authed(user) |> get(~p"/api/v1/orders") |> json_response(200)
        |> Map.fetch!("data")
        |> Map.new(&{&1["id"], &1["can_reorder"]})

      assert flags == %{done.id => true, open.id => false, food.id => false}

      assert %{"data" => %{"can_reorder" => true, "brand_name" => "Fresh Mart"}} =
               conn |> authed(user) |> get(~p"/api/v1/orders/#{done.id}") |> json_response(200)
    end
  end
end
