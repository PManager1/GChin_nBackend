defmodule Udo.Brands do
  @moduledoc "Brands context."
  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Brands.{Brand, BrandLocation}
  alias Udo.Geofencing

  @doc """
  Public brand listing for the iOS home screen (Grocery / Food / Drinks tabs).
  Port of GetBrands from the Go backend.

  Supported params (all optional):
    "type"                   - brand_type, e.g. "grocery"
    "filterByActivePolygons" - "true" keeps only brands with an active location inside an active polygon
    "lat", "lng", "maxDistance" - keeps only brands with an active location within maxDistance miles
  """
  def list_public_brands(params) do
    from(b in Brand, where: b.is_active == true, order_by: [asc: b.name])
    |> filter_type(params["type"])
    |> Repo.all()
    |> maybe_filter_by_polygons(params["filterByActivePolygons"] == "true")
    |> maybe_filter_by_distance(
      parse_float(params["lat"]),
      parse_float(params["lng"]),
      parse_float(params["maxDistance"])
    )
  end

  defp filter_type(query, type) when type in [nil, ""], do: query
  defp filter_type(query, type), do: where(query, [b], b.brand_type == ^type)

  # Like Go: if there are no active polygons, don't filter at all.
  defp maybe_filter_by_polygons(brands, false), do: brands
  defp maybe_filter_by_polygons([], _), do: []

  defp maybe_filter_by_polygons(brands, true) do
    case Geofencing.list_active_polygons() do
      [] ->
        brands

      polygons ->
        keep_brands_with_location(brands, fn {lat, lng} ->
          Enum.any?(polygons, &Geofencing.point_in_polygon?(lat, lng, &1.coordinates))
        end)
    end
  end

  defp maybe_filter_by_distance([], _lat, _lng, _max), do: []

  defp maybe_filter_by_distance(brands, lat, lng, max)
       when is_number(lat) and is_number(lng) and is_number(max) and max > 0 do
    keep_brands_with_location(brands, fn {loc_lat, loc_lng} ->
      Geofencing.haversine_miles(lat, lng, loc_lat, loc_lng) <= max
    end)
  end

  defp maybe_filter_by_distance(brands, _lat, _lng, _max), do: brands

  defp keep_brands_with_location(brands, location_ok?) do
    brand_ids = Enum.map(brands, & &1.id)

    matching_ids =
      from(l in BrandLocation,
        where:
          l.brand_id in ^brand_ids and l.is_active == true and
            not is_nil(l.latitude) and not is_nil(l.longitude),
        select: {l.brand_id, l.latitude, l.longitude}
      )
      |> Repo.all()
      |> Enum.filter(fn {_id, lat, lng} -> location_ok?.({lat, lng}) end)
      |> MapSet.new(fn {id, _, _} -> id end)

    Enum.filter(brands, &MapSet.member?(matching_ids, &1.id))
  end

  defp parse_float(nil), do: nil

  defp parse_float(val) when is_binary(val) do
    case Float.parse(val) do
      {f, _} -> f
      :error -> nil
    end
  end
end
