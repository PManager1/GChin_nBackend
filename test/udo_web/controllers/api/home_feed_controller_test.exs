defmodule UdoWeb.Api.HomeFeedControllerTest do
  use UdoWeb.ConnCase

  alias Udo.Repo
  alias Udo.Brands.Brand

  setup do
    for {name, type, tags} <- [
          {"Taco Spot", "restaurant", ["mexican"]},
          {"Corner Deli", "localBusiness", ["sandwich"]},
          {"Bean Coffee", "convenience", ["coffee"]},
          {"Fresh Mart", "grocery", ["produce"]}
        ] do
      %Brand{}
      |> Brand.changeset(%{id: Brand.new_id(), name: name, brand_type: type, tags: tags})
      |> Repo.insert!()
    end

    :ok
  end

  defp names(conn, query) do
    body = conn |> get("/api/v1/homefeed?" <> query) |> json_response(200)
    body["sections"] |> hd() |> Map.fetch!("restaurants") |> Enum.map(& &1["restaurantName"])
  end

  test "food returns restaurants and local businesses", %{conn: conn} do
    assert names(conn, "category=food") == ["Corner Deli", "Taco Spot"]
  end

  test "drinks returns drink-tagged brands", %{conn: conn} do
    assert names(conn, "category=drinks") == ["Bean Coffee"]
  end

  test "all returns food and drinks but not grocery", %{conn: conn} do
    assert names(conn, "") == ["Bean Coffee", "Corner Deli", "Taco Spot"]
  end

  test "tag narrows the list", %{conn: conn} do
    assert names(conn, "category=all&tag=mexican") == ["Taco Spot"]
  end

  test "three sections share the same cards and banners are empty", %{conn: conn} do
    body = conn |> get("/api/v1/homefeed?category=food") |> json_response(200)

    assert body["featured_banners"] == []
    assert Enum.map(body["sections"], & &1["heading"]) ==
             ["Fastest near you", "Most loved", "Most popular local"]
    assert body["sections"] |> Enum.map(& &1["restaurants"]) |> Enum.uniq() |> length() == 1
    assert body["sections"] |> hd() |> Map.fetch!("restaurants") |> hd() |> Map.fetch!("isBrandItem")
  end
end
