defmodule UdoWeb.Api.SearchJSON do
  # Shapes match BrandSuggestion / RecentSearchEntry / RecentlyVisitedBrand in the
  # iOS app (Explore/SearchFood.swift). Strings the app decodes as non-optional
  # are never null. Only the requested sections are included.
  def index(%{query: query} = assigns) do
    %{query: query}
    |> put_section(:brands, assigns.brands, &brand/1)
    |> put_section(:recentSearches, assigns.recent_searches, &recent_search/1)
    |> put_section(:recentlyVisitedBrands, assigns.recent_brands, &visited_brand/1)
  end

  def brands(%{brands: brands}), do: %{brands: Enum.map(brands, &brand/1)}

  defp put_section(map, _key, nil, _fun), do: map
  defp put_section(map, key, items, fun), do: Map.put(map, key, Enum.map(items, fun))

  defp brand(b) do
    %{
      id: b.id,
      name: b.name || "",
      logoUrl: b.logo_url || "",
      bannerUrl: b.banner_url || "",
      brandType: b.brand_type || "",
      tags: b.tags || []
    }
  end

  defp recent_search(s), do: %{query: s.query, count: s.count}

  # visitedAt has second precision: Swift's .iso8601 date decoding rejects fractions.
  defp visited_brand(%{brand: b, visit: v}) do
    %{
      brandId: b.id,
      brandName: b.name || "",
      logoUrl: b.logo_url || "",
      brandType: b.brand_type || "",
      tags: b.tags || [],
      visitedAt: v.last_visited_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }
  end
end
