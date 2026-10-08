defmodule UdoWeb.Api.SearchControllerTest do
  use UdoWeb.ConnCase

  import Ecto.Query

  alias Udo.Accounts
  alias Udo.Accounts.User
  alias Udo.Brands.Brand
  alias Udo.Repo
  alias Udo.Search.{SearchBrandVisit, SearchQuery}

  defp brand!(name, attrs \\ %{}) do
    %Brand{}
    |> Brand.changeset(
      Map.merge(%{id: Brand.new_id(), name: name, brand_type: "restaurant"}, attrs)
    )
    |> Repo.insert!()
  end

  defp user! do
    Repo.insert!(%User{
      id: Ecto.UUID.generate(),
      phone: "+1555#{System.unique_integer([:positive])}"
    })
  end

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Accounts.generate_user_session_token(user))
  end

  setup %{conn: conn} do
    user = user!()
    {:ok, conn: authed(conn, user), user: user}
  end

  describe "GET /api/v1/search" do
    test "requires a token", %{conn: _conn} do
      conn = get(build_conn(), "/api/v1/search?include=history")
      assert json_response(conn, 401)["message"] == "Not authenticated."
    end

    test "include=brands returns only brands, with no nulls", %{conn: conn} do
      brand!("Chick-fil-A", %{logo_url: nil, tags: ["chicken"]})

      body = conn |> get("/api/v1/search?include=brands&q=chick%20fil%20a") |> json_response(200)

      assert body["query"] == "chick fil a"
      refute Map.has_key?(body, "recentSearches")
      refute Map.has_key?(body, "recentlyVisitedBrands")

      assert [
               %{
                 "name" => "Chick-fil-A",
                 "logoUrl" => "",
                 "bannerUrl" => "",
                 "brandType" => "restaurant"
               } = b
             ] =
               body["brands"]

      assert b["tags"] == ["chicken"]
      refute Map.has_key?(b, "type")
    end

    test "echoes the cleaned query", %{conn: conn} do
      body = conn |> get("/api/v1/search?q=%20%20piz%20%20%20za%20") |> json_response(200)
      assert body["query"] == "piz za"
    end

    test "defaults to history without q and brands with q", %{conn: conn} do
      assert conn |> get("/api/v1/search") |> json_response(200) |> Map.keys() |> Enum.sort() ==
               ["query", "recentSearches", "recentlyVisitedBrands"]

      assert conn
             |> get("/api/v1/search?q=pizza")
             |> json_response(200)
             |> Map.keys()
             |> Enum.sort() ==
               ["brands", "query"]
    end

    test "include=brands,history returns both", %{conn: conn} do
      keys =
        conn
        |> get("/api/v1/search?include=brands,history&q=pi")
        |> json_response(200)
        |> Map.keys()

      assert Enum.sort(keys) == ["brands", "query", "recentSearches", "recentlyVisitedBrands"]
    end

    test "rejects unknown include values", %{conn: conn} do
      assert conn |> get("/api/v1/search?include=everything") |> json_response(400)
    end

    test "rejects queries over 100 characters", %{conn: conn} do
      q = String.duplicate("a", 101)
      assert conn |> get("/api/v1/search?q=#{q}") |> json_response(400)
      assert conn |> get("/api/v1/search?q=#{String.duplicate("a", 100)}") |> json_response(200)
    end

    test "with q, history only lists matching searches", %{conn: conn} do
      for q <- ["Pizza", "Sushi", "pizza hut"],
          do: post(conn, "/api/v1/search/history", %{query: q})

      body = conn |> get("/api/v1/search?include=history&q=piz") |> json_response(200)
      assert Enum.map(body["recentSearches"], & &1["query"]) == ["pizza hut", "Pizza"]
    end
  end

  describe "POST /api/v1/search/history" do
    test "records searches newest first and counts repeats ignoring case and spacing", %{
      conn: conn
    } do
      assert conn |> post("/api/v1/search/history", %{query: "Pizza"}) |> json_response(200) == %{
               "success" => true
             }

      post(conn, "/api/v1/search/history", %{query: "Sushi"})
      post(conn, "/api/v1/search/history", %{query: "  PIZ  ZA "})

      body = conn |> get("/api/v1/search?include=history") |> json_response(200)

      assert body["recentSearches"] == [
               %{"query" => "PIZ ZA", "count" => 2},
               %{"query" => "Sushi", "count" => 1}
             ]
    end

    test "rejects junk and overlong queries", %{conn: conn} do
      for q <- ["--", "!!", "a", " ", String.duplicate("x", 101), 42] do
        assert conn |> post("/api/v1/search/history", %{query: q}) |> json_response(422)
      end

      assert Repo.aggregate(SearchQuery, :count) == 0
    end

    test "requires query or brandId", %{conn: conn} do
      assert conn |> post("/api/v1/search/history", %{}) |> json_response(422)
    end

    test "records a brand visit by id and reads name and logo from brands", %{conn: conn} do
      brand =
        brand!("Taco Spot", %{
          logo_url: "https://x/logo.png",
          tags: ["mexican"],
          brand_type: "grocery"
        })

      conn
      |> post("/api/v1/search/history", %{
        brandId: brand.id,
        brandName: "Fake",
        logoUrl: "https://evil"
      })
      |> json_response(200)

      body = conn |> get("/api/v1/search?include=history") |> json_response(200)

      assert [
               %{
                 "brandId" => id,
                 "brandName" => "Taco Spot",
                 "logoUrl" => "https://x/logo.png",
                 "brandType" => "grocery",
                 "tags" => ["mexican"]
               } = v
             ] =
               body["recentlyVisitedBrands"]

      assert id == brand.id
      assert v["visitedAt"] =~ ~r/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/
    end

    test "unknown or inactive brands are rejected and nothing is saved", %{conn: conn} do
      inactive = brand!("Gone", %{is_active: false})

      assert conn |> post("/api/v1/search/history", %{brandId: "nope"}) |> json_response(422)
      assert conn |> post("/api/v1/search/history", %{brandId: inactive.id}) |> json_response(422)

      # A valid query in the same request is rolled back too.
      assert conn
             |> post("/api/v1/search/history", %{query: "pizza", brandId: "nope"})
             |> json_response(422)

      assert Repo.aggregate(SearchQuery, :count) == 0
      assert Repo.aggregate(SearchBrandVisit, :count) == 0
    end

    test "renamed and deactivated brands are reflected in visits", %{conn: conn} do
      a = brand!("Old Name")
      b = brand!("Soon Closed")
      post(conn, "/api/v1/search/history", %{brandId: a.id})
      post(conn, "/api/v1/search/history", %{brandId: b.id})

      a |> Brand.update_changeset(%{name: "New Name"}) |> Repo.update!()
      b |> Brand.update_changeset(%{is_active: false}) |> Repo.update!()

      body = conn |> get("/api/v1/search?include=history") |> json_response(200)
      assert Enum.map(body["recentlyVisitedBrands"], & &1["brandName"]) == ["New Name"]
    end

    test "keeps only the newest 10 searches, even within the same second", %{
      conn: conn,
      user: user
    } do
      for i <- 1..12, do: post(conn, "/api/v1/search/history", %{query: "query #{i}"})

      body = conn |> get("/api/v1/search?include=history") |> json_response(200)

      assert Enum.map(body["recentSearches"], & &1["query"]) ==
               for(i <- 12..3//-1, do: "query #{i}")

      assert Repo.aggregate(from(s in SearchQuery, where: s.user_id == ^user.id), :count) == 10
    end

    test "keeps only the newest 20 brand visits", %{conn: conn} do
      brands = for i <- 1..22, do: brand!("Brand #{i}")
      for b <- brands, do: post(conn, "/api/v1/search/history", %{brandId: b.id})

      assert Repo.aggregate(SearchBrandVisit, :count) == 20
    end

    test "history is per user", %{conn: conn} do
      post(conn, "/api/v1/search/history", %{query: "mine"})

      other = build_conn() |> authed(user!())

      assert other
             |> get("/api/v1/search?include=history")
             |> json_response(200)
             |> Map.get("recentSearches") == []
    end
  end

  describe "DELETE /api/v1/search/history" do
    setup %{conn: conn} do
      brand = brand!("Taco Spot")
      post(conn, "/api/v1/search/history", %{query: "tacos", brandId: brand.id})
      :ok
    end

    test "requires a valid type and deletes nothing otherwise", %{conn: conn} do
      assert conn |> delete("/api/v1/search/history") |> json_response(400)
      assert conn |> delete("/api/v1/search/history?type=everything") |> json_response(400)

      assert Repo.aggregate(SearchQuery, :count) == 1
      assert Repo.aggregate(SearchBrandVisit, :count) == 1
    end

    test "type=searches clears only searches", %{conn: conn} do
      assert conn |> delete("/api/v1/search/history?type=searches") |> json_response(200)
      assert Repo.aggregate(SearchQuery, :count) == 0
      assert Repo.aggregate(SearchBrandVisit, :count) == 1
    end

    test "type=brands clears only visits", %{conn: conn} do
      conn |> delete("/api/v1/search/history?type=brands") |> json_response(200)
      assert Repo.aggregate(SearchQuery, :count) == 1
      assert Repo.aggregate(SearchBrandVisit, :count) == 0
    end

    test "type=all clears both", %{conn: conn} do
      conn |> delete("/api/v1/search/history?type=all") |> json_response(200)
      assert Repo.aggregate(SearchQuery, :count) == 0
      assert Repo.aggregate(SearchBrandVisit, :count) == 0
    end
  end

  describe "GET /api/v1/brands/search-by-tag (legacy)" do
    test "is public and keeps the old {brands: [...]} shape" do
      brand!("H.E.B", %{search_aliases: ["HEB"]})

      body = build_conn() |> get("/api/v1/brands/search-by-tag?q=heb") |> json_response(200)
      assert [%{"name" => "H.E.B", "logoUrl" => ""}] = body["brands"]
    end

    test "is not swallowed by /brands/:id" do
      body = build_conn() |> get("/api/v1/brands/search-by-tag?q=x") |> json_response(200)
      assert body == %{"brands" => []}
    end
  end
end
