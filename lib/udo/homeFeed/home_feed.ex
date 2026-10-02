defmodule Udo.HomeFeed do
  @moduledoc """
  Home feed for the iOS home screen (All / Food / Drinks tabs).

  One endpoint serves every tab; the `category` param picks which brands are shown.
  The three section headings are cosmetic: every section gets the same card list.
  """
  alias Udo.Brands

  @food_types ~w(restaurant localBusiness)
  @drink_tags ~w(coffee bubble_tea juice smoothie soda tea energy_drink milkshake lemonade)
  @headings ["Fastest near you", "Most loved", "Most popular local"]

  @doc """
  Supported params (all optional):
    "category"               - "all" (default), "food" or "drinks"
    "tag"                    - keeps only brands with this tag, e.g. "coffee"
    "filterByActivePolygons" - "true" keeps only brands inside an active polygon
    "lat", "lng", "maxDistance" - keeps only brands within maxDistance miles
  """
  def get_feed(params) do
    brands =
      params
      |> Map.take(~w(filterByActivePolygons lat lng maxDistance))
      |> Brands.list_public_brands()
      |> filter_category(params["category"])
      |> filter_tag(params["tag"])

    %{banners: [], headings: @headings, brands: brands}
  end

  defp filter_category(brands, "food"), do: Enum.filter(brands, &food?/1)
  defp filter_category(brands, "drinks"), do: Enum.filter(brands, &drink?/1)
  defp filter_category(brands, _all), do: Enum.filter(brands, &(food?(&1) or drink?(&1)))

  defp filter_tag(brands, tag) when tag in [nil, ""], do: brands
  defp filter_tag(brands, tag), do: Enum.filter(brands, &(tag in (&1.tags || [])))

  defp food?(brand), do: brand.brand_type in @food_types
  defp drink?(brand), do: Enum.any?(brand.tags || [], &(&1 in @drink_tags))
end
