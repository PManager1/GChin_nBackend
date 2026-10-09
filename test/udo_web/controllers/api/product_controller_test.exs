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
end
