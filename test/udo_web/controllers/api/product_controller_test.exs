defmodule UdoWeb.Admin.ProductControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.CatalogFixtures

  setup do
    store = store!()
    product!(store, "Milk", "3.49", description: "1 gal")
    product!(store, "Bread", "2.10")
    product!(store, "Hidden", "1.00", available: false)
    product!(store, "Old", "1.00", discontinued_at: ~N[2026-01-01 00:00:00])
    {:ok, store: store}
  end

  describe "GET /api/v1/brands/:brand_id/aisles?view=store" do
    test "returns only shoppable items, sorted, in the iOS shape", %{conn: conn, store: store} do
      body = conn |> get(~p"/api/v1/brands/#{store.id}/aisles?view=store") |> json_response(200)

      assert %{"brandId" => brand_id, "aisles" => [%{"category" => "Other", "items" => items}]} = body
      assert brand_id == store.id
      assert Enum.map(items, & &1["name"]) == ["Bread", "Milk"]

      milk = Enum.find(items, &(&1["name"] == "Milk"))

      assert Map.keys(milk) |> Enum.sort() ==
               ~w(available description id name price raw_image_url tags)

      assert %{"price" => 3.49, "description" => "1 gal", "available" => true, "tags" => []} = milk
      assert is_binary(milk["id"]) and milk["id"] != ""
    end
  end

  describe "GET /api/v1/brands/:brand_id/aisles" do
    test "without view=store keeps the admin list (hidden items and admin fields)", %{conn: conn, store: store} do
      body = conn |> get(~p"/api/v1/brands/#{store.id}/aisles") |> json_response(200)

      items = Enum.flat_map(body["aisles"], & &1["items"])
      assert "Hidden" in Enum.map(items, & &1["name"])
      assert Enum.all?(items, &Map.has_key?(&1, "adminNote"))
    end
  end

  describe "PATCH /api/v1/admin/brands/:brand_id/products/:id category" do
    setup %{conn: conn, store: store} do
      token = Udo.Accounts.generate_user_session_token(Udo.PickingFixtures.admin!())
      %{product: product} = product!(store, "Cheese", "4.00")

      dairy =
        Udo.Repo.insert!(%Udo.Brands.BrandAisle{id: Udo.Brands.Brand.new_id(), name: "Dairy", brand_id: store.id})

      {:ok,
       conn: put_req_header(conn, "authorization", "Bearer " <> token),
       path: ~p"/api/v1/admin/brands/#{store.id}/products/#{product.id}",
       dairy: dairy}
    end

    test "moves the item to another category and back to Uncategorized", %{conn: conn, path: path} do
      assert %{"item" => %{"category" => "Dairy"}} =
               conn |> patch(path, %{category: "Dairy"}) |> json_response(200)

      assert %{"item" => %{"category" => ""}} =
               conn |> patch(path, %{category: "Uncategorized"}) |> json_response(200)
    end

    test "leaves the category alone when none is sent", %{conn: conn, path: path} do
      conn |> patch(path, %{category: "Dairy"}) |> json_response(200)

      assert %{"item" => %{"category" => "Dairy", "price" => 5.0}} =
               conn |> patch(path, %{price: 5}) |> json_response(200)
    end

    test "refuses a category the store doesn't have", %{conn: conn, path: path} do
      assert %{"message" => "This store has no category with that name"} =
               conn |> patch(path, %{category: "Nope"}) |> json_response(422)
    end
  end
end
