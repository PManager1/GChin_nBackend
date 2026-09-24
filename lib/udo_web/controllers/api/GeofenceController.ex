defmodule UdoWeb.Admin.GeofenceController do
  @moduledoc """
  Admin API for the GeoFencing screen. Paths stay /polygons to match
  what the Svelte admin calls.
  """
  use UdoWeb, :controller

  alias Udo.Geofencing

  # GET /api/v1/admin/polygons
  def index(conn, _params) do
    json(conn, Geofencing.list_polygons())
  end

  # POST /api/v1/admin/polygons
  def create(conn, params) do
    case Geofencing.create_polygon(params) do
      {:ok, polygon} -> conn |> put_status(:created) |> json(polygon)
      {:error, error} -> send_error(conn, error)
    end
  end

  # PUT /api/v1/admin/polygons/:id
  def update(conn, %{"id" => id} = params) do
    case Geofencing.update_polygon(id, Map.delete(params, "id")) do
      # `success` kept for clients written against the Go API
      {:ok, polygon} -> json(conn, Map.put(polygon, :success, true))
      {:error, error} -> send_error(conn, error)
    end
  end

  # DELETE /api/v1/admin/polygons/:id
  def delete(conn, %{"id" => id}) do
    case Geofencing.delete_polygon(id) do
      {:ok, _polygon} -> json(conn, %{success: true})
      {:error, error} -> send_error(conn, error)
    end
  end

  defp send_error(conn, :not_found) do
    conn |> put_status(:not_found) |> json(%{error: "Polygon not found"})
  end

  defp send_error(conn, %Ecto.Changeset{} = changeset) do
    errors =
      Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
        Enum.reduce(opts, msg, fn {key, value}, acc ->
          String.replace(acc, "%{#{key}}", to_string(value))
        end)
      end)

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Invalid polygon", details: errors})
  end
end
