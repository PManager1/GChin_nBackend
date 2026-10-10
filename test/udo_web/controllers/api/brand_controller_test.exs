defmodule UdoWeb.BrandControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.CatalogFixtures, only: [store!: 1]
  import Udo.PickingFixtures, only: [admin!: 0]

  setup %{conn: conn} do
    token = Udo.Accounts.generate_user_session_token(admin!())
    {:ok, conn: put_req_header(conn, "authorization", "Bearer " <> token)}
  end

  describe "recently used brands" do
    test "open saves brands newest first, without duplicates, max 5", %{conn: conn} do
      brands = for n <- 1..6, do: store!(%{name: "Store #{n}"})
      [b1, b2 | _] = brands

      for b <- brands ++ [b1], do: conn |> post(~p"/api/v1/admin/brands/#{b.id}/open") |> json_response(200)

      ids = Udo.Personalize.recent_brand_ids()
      assert length(ids) == 5
      assert hd(ids) == b1.id
      assert ids == Enum.uniq(ids)
      refute b2.id in ids
    end

    test "index sends recentBrands on page 1 only, in saved order", %{conn: conn} do
      a = store!(%{name: "Alpha"})
      b = store!(%{name: "Beta"})
      conn |> post(~p"/api/v1/admin/brands/#{a.id}/open") |> json_response(200)
      conn |> post(~p"/api/v1/admin/brands/#{b.id}/open") |> json_response(200)

      page1 = conn |> get(~p"/api/v1/admin/brands?page=1") |> json_response(200)
      assert Enum.map(page1["recentBrands"], & &1["id"]) == [b.id, a.id]

      page2 = conn |> get(~p"/api/v1/admin/brands?page=2") |> json_response(200)
      refute Map.has_key?(page2, "recentBrands")
    end

    test "deleted brands drop out of recentBrands", %{conn: conn} do
      {:ok, _} = Udo.Personalize.update(%{"recentBrands" => ["gone-brand"]})

      body = conn |> get(~p"/api/v1/admin/brands") |> json_response(200)
      assert body["recentBrands"] == []
    end
  end
end
