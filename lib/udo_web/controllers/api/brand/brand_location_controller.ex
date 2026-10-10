defmodule UdoWeb.BrandLocationController do
  use UdoWeb, :controller
  alias Udo.BrandLocations

  # def index(conn, %{"id" => brand_id}) do
  #   brand_locations = BrandLocations.list_brand_locations(%{"brand_id" => brand_id})
  #   json(conn, %{data: brand_locations})
  # end

  def index(conn, params) do
    brand_id = params["brand_id"] || params["brandId"] || params["id"]
    brand_locations = BrandLocations.list_brand_locations(%{"brand_id" => brand_id})

    render(conn, :index, brand_locations: brand_locations)
  end

  def create(conn, %{"query" => query} = params) do
    brand_id = params["id"] || params["brand_id"]
    case BrandLocations.fetch_google_places(brand_id, query) do
      {:ok, results} ->
        json(conn, %{results: results})

      {:error, reason} ->
        conn
        |> put_status(:bad_request)
        |> json(%{error: reason})
    end
  end

  def create(conn, params) do
    brand_id = params["brand_id"] || params["id"]
    allowed_keys = [
      "name", "address", "city", "state", "zip_code", "country",
      "latitude", "longitude", "store_number", "brand_type",
      "hours", "delivery_radius", "delivery_enabled", "pickup_enabled",
      "is_active", "phone", "email", "zone", "blacklisted_item_ids"
    ]
    attrs = params
    |> Map.new()
    |> Map.take(allowed_keys)
    |> Map.put("brand_id", brand_id)

    case BrandLocations.create_brand_location(attrs) do
      {:ok, brand_location} ->
        conn
        |> put_status(:created)
        |> json(%{data: brand_location})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: Ecto.Changeset.traverse_errors(changeset, &UdoWeb.ErrorHelpers.translate_error/1)})
    end
  end

  def fetch_google(conn, %{"id" => brand_id} = params) do
    query = params["query"] || ""
    case BrandLocations.fetch_google_places(brand_id, query) do
      {:ok, results} ->
        json(conn, %{results: results})

      {:error, reason} ->
        conn
        |> put_status(:bad_request)
        |> json(%{error: reason})
    end
  end

  # FIX (warning): the {:error, _} clause below can never match (address_autocomplete always returns {:ok, _}). Remove it. In the next autocomplete clause, rename _conn to conn.
  def autocomplete(conn, %{"query" => query}) when byte_size(query) > 0 do
    case BrandLocations.address_autocomplete(query) do
      {:ok, results} ->
        json(conn, %{predictions: results})

      {:error, _} ->
        json(conn, %{predictions: []})
    end
  end

  def autocomplete(_conn, _params) do
    _conn
    |> json(%{predictions: []})
  end

  def show(conn, %{"id" => id}) do
    brand_location = BrandLocations.get_brand_location!(id)
    json(conn, %{data: brand_location})
  end

  def update(conn, %{"id" => id} = params) do
    brand_location = BrandLocations.get_brand_location!(id)
    attrs = Map.delete(params, "id")

    case BrandLocations.update_brand_location(brand_location, attrs) do
      {:ok, updated_brand_location} ->
        json(conn, %{data: updated_brand_location})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: Ecto.Changeset.traverse_errors(changeset, &UdoWeb.ErrorHelpers.translate_error/1)})
    end
  end

  def delete(conn, %{"id" => id}) do
    brand_location = BrandLocations.get_brand_location!(id)

    with {:ok, _brand_location} <- BrandLocations.delete_brand_location(brand_location) do
      send_resp(conn, :no_content, "")
    end
  end

  def delete_all(conn, %{"id" => brand_id}) do
    BrandLocations.delete_all_for_brand(brand_id)
    send_resp(conn, :no_content, "")
  end

end
