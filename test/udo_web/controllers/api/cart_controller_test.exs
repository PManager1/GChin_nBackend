defmodule UdoWeb.Api.CartControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.CatalogFixtures
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Carts

  setup do
    user = user!()
    store = store!()
    milk = product!(store, "Milk", "3.49", description: "1 gal")
    eggs = product!(store, "Eggs", "4.20")
    {:ok, user: user, store: store, milk: milk, eggs: eggs}
  end

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  defp put_qty(conn, user, store, product_id, qty, extra \\ %{}) do
    conn
    |> authed(user)
    |> put(~p"/api/v1/carts/#{store.id}/items", Map.merge(%{"product_id" => product_id, "quantity" => qty}, extra))
  end

  defp lines(%{"cart" => %{"items" => items}}), do: Enum.map(items, &{&1["name"], &1["quantity"], &1["price"]})

  describe "product_key/1" do
    test "a line without a product id keeps its old key, byte for byte" do
      # A real line saved by the web before keys used product ids.
      line = %{brand_id: "6a221d390513e7089e31b5b3", name: "Mandarins, Bag", description: "3 lb"}
      assert Carts.product_key(line) == "a2f6067855164b906b05edbb2b1a596b047cdd529077c533dd7ef67691dc4248"
      assert Carts.product_key(Map.put(line, :product_id, nil)) == Carts.product_key(line)
    end

    test "a catalog line is keyed by its product id" do
      assert Carts.product_key(%{product_id: "p_1", brand_id: "b", name: "Milk", description: ""}) == "p_1"
    end
  end

  test "GET returns the cart as JSON, filled or empty", %{conn: conn, user: user, store: store, milk: milk} do
    assert %{"success" => true, "cart" => %{"items" => [], "server_cart" => true, "summary" => %{"total" => "0.00"}}} =
             conn |> authed(user) |> get(~p"/api/v1/carts/#{store.id}") |> json_response(200)

    put_qty(conn, user, store, milk.product.id, 2)

    assert %{"cart" => cart} = conn |> authed(user) |> get(~p"/api/v1/carts/#{store.id}") |> json_response(200)
    assert [%{"product_id" => id, "product_key" => id, "quantity" => 2, "price" => "3.49", "available" => true}] = cart["items"]
    assert id == milk.product.id
    # 6.98 + 5.00 + 1.50, before tax: tax comes from Stripe at checkout. "0.00" only so old app
    # builds can read it; tax_pending tells the app to show "Tax calculated at checkout".
    assert %{"subtotal" => "6.98", "delivery_fee" => "5.00", "delivery_is_estimate" => true, "service_fee" => "1.50",
             "tax" => "0.00", "tax_pending" => true, "total" => "13.48", "item_count" => 2} = cart["summary"]
  end

  test "PUT sets absolute quantities at the catalog price", %{conn: conn, user: user, store: store, milk: milk} do
    body = put_qty(conn, user, store, milk.product.id, 3, %{"price" => "0.01", "name" => "Free"}) |> json_response(200)
    assert lines(body) == [{"Milk", 3, "3.49"}]

    assert lines(put_qty(conn, user, store, milk.product.id, 1) |> json_response(200)) == [{"Milk", 1, "3.49"}]
    # The same request again changes nothing.
    assert lines(put_qty(conn, user, store, milk.product.id, 1) |> json_response(200)) == [{"Milk", 1, "3.49"}]
    assert lines(put_qty(conn, user, store, milk.product.id, 0) |> json_response(200)) == []
  end

  test "PUT refuses unknown products and bad quantities", %{conn: conn, user: user, store: store, milk: milk} do
    assert %{"error" => "unavailable"} = put_qty(conn, user, store, "nope", 1) |> json_response(422)
    assert %{"error" => "quantity_too_large"} = put_qty(conn, user, store, milk.product.id, 150) |> json_response(422)
    assert %{"error" => "invalid_quantity"} = put_qty(conn, user, store, milk.product.id, 1.5) |> json_response(422)
    assert %{"error" => "invalid_quantity"} = put_qty(conn, user, store, milk.product.id, "1.5") |> json_response(422)
    assert %{"error" => "brand_not_found"} = put_qty(conn, user, %{id: "no-store"}, milk.product.id, 1) |> json_response(404)
    assert Carts.get_cart(user.id, store.id) == nil
  end

  test "a line the store stopped selling shows unavailable and can still be removed", %{conn: conn, user: user, store: store, milk: milk} do
    put_qty(conn, user, store, milk.product.id, 2)
    Udo.Repo.update!(Ecto.Changeset.change(milk.product, discontinued_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)))

    assert %{"cart" => %{"items" => [%{"available" => false}]}} =
             conn |> authed(user) |> get(~p"/api/v1/carts/#{store.id}") |> json_response(200)

    assert lines(put_qty(conn, user, store, milk.product.id, 0) |> json_response(200)) == []
  end

  test "DELETE empties the cart", %{conn: conn, user: user, store: store, milk: milk} do
    put_qty(conn, user, store, milk.product.id, 2)
    assert lines(conn |> authed(user) |> delete(~p"/api/v1/carts/#{store.id}") |> json_response(200)) == []
  end

  test "an app write reaches the web pages (PubSub)", %{conn: conn, user: user, store: store, milk: milk} do
    Carts.subscribe(user.id)
    put_qty(conn, user, store, milk.product.id, 1)
    store_id = store.id
    assert_receive {:cart_updated, ^store_id}
  end

  test "the same product added on the web and in the app is one line", %{conn: conn, user: user, store: store, milk: milk} do
    # What GStoreCartHandlers saves for a store-page add.
    {:ok, _} =
      Carts.add_item(user.id, store.id, %{product_id: milk.product.id, brand_id: store.id, name: "Milk", description: "1 gal", price: Decimal.new("3.49")})

    assert lines(put_qty(conn, user, store, milk.product.id, 2) |> json_response(200)) == [{"Milk", 2, "3.49"}]
  end

  test "two menu items with the same name and description stay two lines", %{conn: conn, user: user, store: store} do
    small = product!(store, "Wings", "14.99", description: "Buffalo")
    party = product!(store, "Wings", "67.49", description: "Buffalo")
    put_qty(conn, user, store, small.product.id, 1)
    body = put_qty(conn, user, store, party.product.id, 1) |> json_response(200)
    assert body |> lines() |> Enum.sort() == [{"Wings", 1, "14.99"}, {"Wings", 1, "67.49"}]
  end

  describe "merge (sign-in)" do
    defp merge(conn, user, store, lines) do
      conn |> authed(user) |> post(~p"/api/v1/carts/#{store.id}/merge", %{"lines" => lines})
    end

    test "the server's quantity wins; new products are added", %{conn: conn, user: user, store: store, milk: milk, eggs: eggs} do
      put_qty(conn, user, store, milk.product.id, 2)

      body =
        merge(conn, user, store, [
          %{"product_id" => milk.product.id, "quantity" => 5},
          %{"product_id" => eggs.product.id, "quantity" => 1}
        ])
        |> json_response(200)

      assert body |> lines() |> Enum.sort() == [{"Eggs", 1, "4.20"}, {"Milk", 2, "3.49"}]
    end

    test "zero and negative lines are ignored; the same product twice counts once", %{conn: conn, user: user, store: store, milk: milk, eggs: eggs} do
      body =
        merge(conn, user, store, [
          %{"product_id" => eggs.product.id, "quantity" => 0},
          %{"product_id" => eggs.product.id, "quantity" => -1},
          %{"product_id" => milk.product.id, "quantity" => 2},
          %{"product_id" => milk.product.id, "quantity" => 3}
        ])
        |> json_response(200)

      assert lines(body) == [{"Milk", 5, "3.49"}]
    end

    test "products the store no longer sells are skipped and listed", %{conn: conn, user: user, store: store, milk: milk} do
      body = merge(conn, user, store, [%{"product_id" => "gone", "quantity" => 1}, %{"product_id" => milk.product.id, "quantity" => 1}]) |> json_response(200)
      assert lines(body) == [{"Milk", 1, "3.49"}]
      assert body["skipped"] == [%{"product_id" => "gone", "reason" => "unavailable"}]
    end

    test "at most 100 lines per request", %{conn: conn, user: user, store: store} do
      lines = for i <- 1..101, do: %{"product_id" => "p#{i}", "quantity" => 1}
      assert %{"error" => "too_many_lines"} = merge(conn, user, store, lines) |> json_response(422)
    end
  end

  describe "food stores keep their cart on the phone" do
    setup do
      diner = store!(%{name: "Wing Spot", brand_type: "restaurant"})
      {:ok, diner: diner, wings: product!(diner, "Wings", "14.99")}
    end

    test "GET is an empty cart with server_cart false; writes are refused", %{conn: conn, user: user, diner: diner, wings: wings} do
      assert %{"cart" => %{"server_cart" => false, "items" => []}} =
               conn |> authed(user) |> get(~p"/api/v1/carts/#{diner.id}") |> json_response(200)

      assert %{"error" => "local_cart_store"} = put_qty(conn, user, diner, wings.product.id, 1) |> json_response(422)
      assert %{"error" => "local_cart_store"} =
               conn |> authed(user) |> post(~p"/api/v1/carts/#{diner.id}/merge", %{"lines" => []}) |> json_response(422)
    end
  end

  describe "older routes follow the same rules" do
    test "POST adds one at the catalog price and needs a product id", %{conn: conn, user: user, store: store, milk: milk} do
      post_item = fn body -> conn |> authed(user) |> post(~p"/api/v1/carts/#{store.id}/items", body) end

      assert lines(post_item.(%{"product_id" => milk.product.id, "price" => "0.01"}) |> json_response(200)) == [{"Milk", 1, "3.49"}]
      assert lines(post_item.(%{"product_id" => milk.product.id}) |> json_response(200)) == [{"Milk", 2, "3.49"}]
      assert %{"error" => "product_required"} = post_item.(%{"name" => "Milk", "price" => "0.01"}) |> json_response(422)
    end

    test "PUT by product_key changes only the quantity, within the cap", %{conn: conn, user: user, store: store, milk: milk} do
      put_qty(conn, user, store, milk.product.id, 1)
      by_key = fn qty -> conn |> authed(user) |> put(~p"/api/v1/carts/#{store.id}/items/#{milk.product.id}", %{"quantity" => qty}) end

      assert lines(by_key.("4") |> json_response(200)) == [{"Milk", 4, "3.49"}]
      assert %{"error" => "quantity_too_large"} = by_key.(150) |> json_response(422)
    end
  end

  describe "ownership" do
    test "another user never sees or changes this cart", %{conn: conn, user: user, store: store, milk: milk} do
      put_qty(conn, user, store, milk.product.id, 2)
      other = user!()

      assert %{"cart" => %{"items" => []}} = conn |> authed(other) |> get(~p"/api/v1/carts/#{store.id}") |> json_response(200)
      conn |> authed(other) |> delete(~p"/api/v1/carts/#{store.id}") |> json_response(200)
      conn |> authed(other) |> put(~p"/api/v1/carts/#{store.id}/items/#{milk.product.id}", %{"quantity" => 9}) |> json_response(404)
      put_qty(conn, other, store, milk.product.id, 7)

      assert [%{quantity: 2}] = Carts.get_cart(user.id, store.id).items
      assert [%{quantity: 7}] = Carts.get_cart(other.id, store.id).items
    end
  end

  test "/carts/active keeps its shape and isn't read as a store id", %{conn: conn, user: user, store: store, milk: milk} do
    put_qty(conn, user, store, milk.product.id, 2)

    assert %{"success" => true, "carts" => [cart]} = conn |> authed(user) |> get(~p"/api/v1/carts/active") |> json_response(200)
    assert cart |> Map.keys() |> Enum.sort() == ~w(brand_id brand_logo_url brand_name id item_count server_cart)
    assert cart["item_count"] == 2
    assert cart["server_cart"] == true
  end

  test "/carts/active marks restaurant carts (made on the web) server_cart false", %{conn: conn, user: user, store: store, milk: milk} do
    put_qty(conn, user, store, milk.product.id, 1)
    diner = store!(%{name: "Wing Spot", brand_type: "restaurant"})
    wings = product!(diner, "Wings", "14.99")
    # What the web /store page saves.
    {:ok, _} = Carts.add_item(user.id, diner.id, %{product_id: wings.product.id, name: "Wings", description: "", price: "14.99"})

    assert %{"carts" => carts} = conn |> authed(user) |> get(~p"/api/v1/carts/active") |> json_response(200)
    assert carts |> Enum.map(&{&1["brand_id"], &1["server_cart"]}) |> Enum.sort() == Enum.sort([{store.id, true}, {diner.id, false}])
  end
end
