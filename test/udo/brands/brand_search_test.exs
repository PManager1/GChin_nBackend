defmodule Udo.Brands.BrandSearchTest do
  use Udo.DataCase, async: true

  alias Udo.Brands.{Brand, BrandSearch}
  alias Udo.Repo

  defp brand!(name, attrs \\ %{}) do
    %Brand{}
    |> Brand.changeset(
      Map.merge(%{id: Brand.new_id(), name: name, brand_type: "restaurant"}, attrs)
    )
    |> Repo.insert!()
  end

  defp names(q), do: q |> BrandSearch.search() |> Enum.map(& &1.name)

  describe "normalize/1" do
    test "lowercases and strips separators, keeping accented letters" do
      assert BrandSearch.normalize("Chick-fil-A") == "chickfila"
      assert BrandSearch.normalize("H.E.B | HEB") == "hebheb"
      assert BrandSearch.normalize("Café Ñandú 123") == "caféñandú123"
      assert BrandSearch.normalize(nil) == ""
    end
  end

  describe "terms/1" do
    test "adds the singular for plurals longer than 3 characters" do
      assert BrandSearch.terms("pizzas") == ["pizzas", "pizza"]
      assert BrandSearch.terms("bus") == ["bus"]
    end

    test "is empty when the normalized query is under 2 characters" do
      assert BrandSearch.terms("--") == []
      assert BrandSearch.terms("a!") == []
      assert BrandSearch.terms("") == []
    end
  end

  describe "search/1" do
    test "matches names regardless of separators" do
      brand!("Chick-fil-A")
      assert names("chick fil a") == ["Chick-fil-A"]
      assert names("chickfila") == ["Chick-fil-A"]
    end

    test "matches aliases and tags with separators" do
      brand!("H.E.B | HEB", %{brand_type: "grocery", search_aliases: ["H-E-B"]})
      brand!("Hip City Veg", %{tags: ["snack_wrap"]})

      assert names("h e b") == ["H.E.B | HEB"]
      assert names("snack wrap") == ["Hip City Veg"]
    end

    test "matches accented names the same way Postgres and Elixir normalize them" do
      brand!("Café Bonjour")
      assert names("café") == ["Café Bonjour"]
      assert names("CAFÉ-bon") == ["Café Bonjour"]
    end

    test "an exact alias outranks a partial name match" do
      brand!("Hebrew Bakery")
      brand!("Texas Grocer", %{search_aliases: ["HEB"]})

      assert names("heb") == ["Texas Grocer", "Hebrew Bakery"]
    end

    test "plurals rank by the singular too" do
      brand!("Best Eats", %{tags: ["pizzas_and_more"]})
      brand!("Pizza Hut")

      assert names("pizzas") == ["Pizza Hut", "Best Eats"]
    end

    test "orders name prefix before name contains before tag contains" do
      brand!("Tacos El Gordo")
      brand!("Best Tacos")
      brand!("Corner Grill", %{tags: ["street_tacos"]})

      assert names("tacos") == ["Tacos El Gordo", "Best Tacos", "Corner Grill"]
    end

    test "excludes inactive brands" do
      brand!("Closed Burger", %{is_active: false})
      brand!("Open Burger")

      assert names("burger") == ["Open Burger"]
    end

    test "returns nothing for queries that normalize below 2 characters" do
      brand!("Anything")
      assert names("--") == []
      assert names("a") == []
    end

    test "limits results" do
      for i <- 1..12, do: brand!("Deli #{i}")
      assert length(BrandSearch.search("deli")) == 10
    end
  end
end
