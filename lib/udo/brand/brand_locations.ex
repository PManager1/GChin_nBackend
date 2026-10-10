defmodule Udo.BrandLocations do
  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Brands.BrandLocation

  def list_brand_locations(params \\ %{}) do
    BrandLocation
    |> filter_by_brand(params["brand_id"])
    |> order_by([l], asc: l.name)
    |> Repo.all()
  end

  @doc """
  Active branches with a map spot, for the /admin/pricing store picker:
  `[%{id, label, address, lat, lng}]`, grocery stores first, then by name.
  `address` is the street line with city, state and zip.
  """
  def located_branches do
    from(l in BrandLocation,
      join: b in Udo.Brands.Brand,
      on: b.id == l.brand_id,
      where: l.is_active == true and not is_nil(l.latitude) and not is_nil(l.longitude),
      order_by: [desc: b.brand_type == "grocery", asc: b.name, asc: l.name],
      select: %{id: l.id, brand: b.name, branch: l.name, lat: l.latitude, lng: l.longitude,
                street: l.address, city: l.city, state: l.state, zip: l.zip_code}
    )
    |> Repo.all()
    |> Enum.map(fn l ->
      state_zip = join([l.state, l.zip], " ")
      %{id: l.id, label: join([l.brand, l.branch], " · "), address: join([l.street, l.city, state_zip], ", "), lat: l.lat, lng: l.lng}
    end)
  end

  defp join(parts, sep) do
    parts |> Enum.map(&(&1 && String.trim(&1))) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(sep)
  end

  def get_brand_location!(id), do: Repo.get!(BrandLocation, id)

  def create_brand_location(attrs) do
    %BrandLocation{}
    |> BrandLocation.changeset(attrs)
    |> Repo.insert()
  end

  def update_brand_location(%BrandLocation{} = brand_location, attrs) do
    brand_location
    |> BrandLocation.changeset(attrs)
    |> Repo.update()
  end

  def delete_brand_location(%BrandLocation{} = brand_location) do
    Repo.delete(brand_location)
  end

  def delete_all_for_brand(brand_id) do
    BrandLocation
    |> where([l], l.brand_id == ^brand_id)
    |> Repo.delete_all()
  end

  def fetch_google_places(_brand_id, query) when byte_size(query) > 0 do
    api_key = Application.fetch_env!(:udo, :google_places) |> Keyword.fetch!(:api_key)
    url =
      "https://maps.googleapis.com/maps/api/place/textsearch/json?query=#{URI.encode(query)}&key=#{api_key}"

    case Req.get(url) do
      {:ok, %{status: 200, body: %{"results" => results}}} ->
        {:ok, results}

      {:ok, %{status: status}} when status != 200 ->
        {:error, "Google API returned status #{status}"}

      {:error, reason} ->
        {:error, "Request failed: #{inspect(reason)}"}

      _ ->
        {:error, "Invalid response from Google Places API"}
    end
  end

  def fetch_google_places(_brand_id, _query), do: {:error, "Query parameter required"}

  def address_autocomplete(query) when byte_size(query) > 0 do
    api_key = Application.fetch_env!(:udo, :google_places) |> Keyword.fetch!(:api_key)

    url =
      "https://maps.googleapis.com/maps/api/place/autocomplete/json?input=#{URI.encode(query)}&key=#{api_key}"

    case Req.get(url) do
      {:ok, %{status: 200, body: %{"predictions" => predictions}}} ->
        {:ok, predictions}

      {:ok, %{status: status}} when status != 200 ->
        {:ok, []}

      {:error, _reason} ->
        {:ok, []}

      _ ->
        {:ok, []}
    end
  end

  def address_autocomplete(_query), do: {:ok, []}

  defp filter_by_brand(query, nil), do: query
  defp filter_by_brand(query, brand_id), do: where(query, [l], l.brand_id == ^brand_id)
end
