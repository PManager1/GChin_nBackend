defmodule Udo.Geo do
  @moduledoc """
  Delivery-zone polygons and distance helpers.

  Polygons live in the `metadata` table as rows with type = "polygon"; the shape
  is in the `data` jsonb column (name, color, active, coordinates: [%{"lat", "lng"}]).
  haversine_miles/4 and point_in_polygon?/3 are ports of the Go helpers.
  """
  import Ecto.Query, warn: false
  alias Udo.Repo

  @doc "All active polygons as %{id, name, coordinates: [{lat, lng}]}."
  def list_active_polygons do
    from(m in "metadata", where: m.type == "polygon", select: %{id: m.id, data: m.data})
    |> Repo.all()
    |> Enum.map(&normalize/1)
    |> Enum.filter(& &1.active)
    |> Enum.reject(&(length(&1.coordinates) < 3))
  end

  defp normalize(%{id: id, data: data}) do
    data = data || %{}

    %{
      id: id,
      name: data["name"],
      active: truthy?(Map.get(data, "active", Map.get(data, "isActive", false))),
      coordinates: data |> Map.get("coordinates", []) |> Enum.flat_map(&to_point/1)
    }
  end

  defp to_point(%{"lat" => lat, "lng" => lng}) when is_number(lat) and is_number(lng), do: [{lat, lng}]
  defp to_point(%{"latitude" => lat, "longitude" => lng}) when is_number(lat) and is_number(lng), do: [{lat, lng}]
  defp to_point(_), do: []

  defp truthy?(v), do: v in [true, "true"]

  # ── Geometry ──
  @earth_radius_miles 3959.0

  @doc "Great-circle distance in miles between two lat/lng points."
  def haversine_miles(lat1, lng1, lat2, lng2) do
    d_lat = deg2rad(lat2 - lat1)
    d_lng = deg2rad(lng2 - lng1)

    a =
      :math.sin(d_lat / 2) * :math.sin(d_lat / 2) +
        :math.cos(deg2rad(lat1)) * :math.cos(deg2rad(lat2)) *
          :math.sin(d_lng / 2) * :math.sin(d_lng / 2)

    @earth_radius_miles * 2 * :math.atan2(:math.sqrt(a), :math.sqrt(1 - a))
  end

  @doc """
  Ray-casting point-in-polygon test. `polygon` is a list of `{lat, lng}` tuples;
  it does not need to be closed (last point == first point).
  """
  def point_in_polygon?(_lat, _lng, polygon) when length(polygon) < 3, do: false

  def point_in_polygon?(lat, lng, polygon) do
    edges = Enum.zip(polygon, [List.last(polygon) | Enum.drop(polygon, -1)])

    Enum.reduce(edges, false, fn {{yi, xi}, {yj, xj}}, inside ->
      crosses = yi > lat != yj > lat and lng < (xj - xi) * (lat - yi) / (yj - yi) + xi
      if crosses, do: not inside, else: inside
    end)
  end

  defp deg2rad(deg), do: deg * :math.pi() / 180
end
