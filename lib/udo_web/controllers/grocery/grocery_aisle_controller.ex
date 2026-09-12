defmodule UdoWeb.GroceryAisleController do
  use UdoWeb, :controller
  alias Udo.Grocery

  # GET /api/brands/:brand_id/aisles
  def show(conn, %{"brand_id" => brand_id}) do
    {:ok, record} = Grocery.get_store_aisles(brand_id)

    json(conn, %{
      store: Map.get(record, :store),
      aisles: Map.get(record, :aisles, [])
    })
  end

  # PUT /api/admin/brands/:brand_id/aisles
  def update(conn, %{"brand_id" => brand_id} = params) do
    case Grocery.save_store_aisles(brand_id, params) do
      {:ok, record} ->
        json(conn, %{status: "success", store: record.store, aisles: record.aisles})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Failed to persist aisles", details: inspect(changeset)})
    end
  end

  # PATCH /api/admin/brands/:brand_id/aisles/:ai/items/:ii
  def patch_item(conn, %{"brand_id" => brand_id, "ai" => ai, "ii" => ii} = item_params) do
    aisle_idx = String.to_integer(ai)
    item_idx = String.to_integer(ii)
    item_data = Map.drop(item_params, ["brand_id", "ai", "ii"])

    case Grocery.patch_item(brand_id, aisle_idx, item_idx, item_data) do
      {:ok, _record} ->
        json(conn, %{status: "success", message: "Item patched successfully"})

      {:error, reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: inspect(reason)})
    end
  end
end
