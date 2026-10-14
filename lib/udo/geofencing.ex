defmodule Udo.Geofencing do
  @moduledoc """
  Geofences: the drawn areas where the company operates.

  Stored in the `metadata` table as rows with type = "polygon". The shape lives
  in the `data` jsonb column:

      %{"name" => "DC Hotspot", "color" => "#f59e0b", "active" => true,
        "coordinates" => [%{"lat" => 38.86, "lng" => -77.02}, ...]}

  Used by the admin GeoFencing screen (create/edit/delete), by
  Udo.Brands.list_public_brands/1 (which brands to show customers), and by the
  service-area check on address save and checkout (`check_location/2`).

  Zero active polygons means service is paused: nowhere is served.
  """
  import Ecto.Query, warn: false
  import Ecto.Changeset

  require Logger

  alias Udo.{Metadata, Repo}

  @type_name "polygon"
  @earth_radius_miles 3959.0
  @fields %{name: :string, color: :string, active: :boolean, coordinates: {:array, :map}}

  # ── Admin CRUD ──

  @doc "All geofences, active and inactive, oldest first, in API (camelCase) shape."
  def list_polygons do
    polygon_query()
    |> order_by([m], asc: m.inserted_at)
    |> Repo.all()
    |> Enum.map(&to_api/1)
  end

  def get_polygon(id) do
    case Repo.get_by(polygon_query(), id: id) do
      nil -> {:error, :not_found}
      row -> {:ok, to_api(row)}
    end
  end

  @doc "Creates a geofence. Requires a name and at least 3 valid points."
  def create_polygon(params) do
    with {:ok, data} <- validate(%{"active" => true}, params) do
      %Metadata{}
      |> Metadata.changeset(%{id: Metadata.new_id(), type: @type_name, data: data})
      |> Repo.insert()
      |> to_result()
    end
  end

  @doc "Partial update: only the fields present in params change."
  def update_polygon(id, params) do
    case Repo.get_by(polygon_query(), id: id) do
      nil ->
        {:error, :not_found}

      row ->
        with {:ok, data} <- validate(row.data || %{}, params) do
          row
          |> Metadata.changeset(%{data: data})
          |> Repo.update()
          |> to_result()
        end
    end
  end

  def delete_polygon(id) do
    case Repo.get_by(polygon_query(), id: id) do
      nil -> {:error, :not_found}
      row -> row |> Repo.delete() |> to_result()
    end
  end

  # ── Used by the brand listing ──

  @doc "Active geofences as %{id, name, coordinates: [{lat, lng}]}, for point-in-polygon checks."
  def list_active_polygons do
    polygon_query()
    |> Repo.all()
    |> Enum.filter(&(Map.get(&1.data || %{}, "active") in [true, "true"]))
    |> Enum.map(fn row ->
      %{id: row.id, name: row.data["name"], coordinates: to_tuples(row.data["coordinates"])}
    end)
    |> Enum.reject(&(length(&1.coordinates) < 3))
  end

  # ── Service-area check ──

  @doc "`:paused` when no polygon is active (nobody can order), otherwise `:active`."
  def service_status do
    if list_active_polygons() == [], do: log_paused(), else: :active
  end

  @doc "True when the point is inside any active polygon. False while paused."
  def in_service_area?(lat, lng), do: check_location(lat, lng) == :ok

  @doc "Checks a point against the active polygons."
  @spec check_location(number() | nil, number() | nil) :: :ok | {:error, :out_of_zone | :paused}
  def check_location(lat, lng) do
    case list_active_polygons() do
      [] ->
        log_paused()
        {:error, :paused}

      polygons ->
        inside? =
          is_number(lat) and is_number(lng) and
            Enum.any?(polygons, &point_in_polygon?(lat, lng, &1.coordinates))

        if inside?, do: :ok, else: {:error, :out_of_zone}
    end
  end

  defp log_paused do
    Logger.warning("[Geofencing] No active service polygons — all orders blocked")
    :paused
  end

  # ── Geometry ──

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

  # ── Private ──

  defp trim(nil), do: nil
  defp trim(value), do: String.trim(value)

  defp polygon_query, do: from(m in Metadata, where: m.type == @type_name)

  # Casts params over the existing data and validates the merged result.
  # Unknown keys already in `existing` (e.g. migrated createdAt) are kept.
  defp validate(existing, params) do
    current = %{
      name: existing["name"],
      color: existing["color"],
      active: existing["active"] in [true, "true"],
      coordinates: existing["coordinates"]
    }

    changeset =
      {current, @fields}
      |> cast(params, Map.keys(@fields))
      |> update_change(:name, &trim/1)
      |> validate_required([:name], message: "is required")
      |> validate_format(:color, ~r/^#[0-9a-fA-F]{6}$/, message: "must be a hex color like #f59e0b")
      |> validate_coordinates()

    case apply_action(changeset, :validate) do
      {:ok, v} ->
        {:ok,
         Map.merge(existing, %{
           "name" => v.name,
           "color" => v.color,
           "active" => v.active,
           "coordinates" => normalize_points(v.coordinates)
         })}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp validate_coordinates(changeset) do
    points = get_field(changeset, :coordinates) || []

    cond do
      length(points) < 3 ->
        add_error(changeset, :coordinates, "needs at least 3 points")

      not Enum.all?(points, &valid_point?/1) ->
        add_error(changeset, :coordinates, "each point needs lat (-90..90) and lng (-180..180)")

      true ->
        changeset
    end
  end

  defp valid_point?(%{"lat" => lat, "lng" => lng}) when is_number(lat) and is_number(lng),
    do: lat >= -90 and lat <= 90 and lng >= -180 and lng <= 180

  defp valid_point?(_), do: false

  defp normalize_points(points) do
    Enum.map(points, fn %{"lat" => lat, "lng" => lng} -> %{"lat" => lat * 1.0, "lng" => lng * 1.0} end)
  end

  defp to_tuples(points) when is_list(points) do
    for %{"lat" => lat, "lng" => lng} <- points, is_number(lat) and is_number(lng), do: {lat, lng}
  end

  defp to_tuples(_), do: []

  defp to_result({:ok, row}), do: {:ok, to_api(row)}
  defp to_result({:error, changeset}), do: {:error, changeset}

  # Same JSON shape the Go API returned.
  defp to_api(%Metadata{} = row) do
    data = row.data || %{}

    %{
      id: row.id,
      name: data["name"],
      color: data["color"],
      active: data["active"] in [true, "true"],
      coordinates: data["coordinates"] || [],
      createdAt: row.inserted_at,
      updatedAt: row.updated_at
    }
  end

  defp deg2rad(deg), do: deg * :math.pi() / 180
end
