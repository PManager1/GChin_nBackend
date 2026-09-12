defmodule UdoWeb.Api.CartController do
  use UdoWeb, :controller
  alias Udo.Carts

  def show(conn, %{"brand_id" => brand_id}) do
    json(conn, %{success: true, cart: Carts.get_cart(conn.assigns.current_user_id, brand_id)})
  end

  def add_item(conn, %{"brand_id" => brand_id} = params) do
    case Carts.add_item(conn.assigns.current_user_id, brand_id, params) do
      {:ok, item} -> json(conn, %{success: true, item: item})
      {:error, changeset} -> conn |> put_status(:unprocessable_entity) |> json(%{success: false, errors: inspect(changeset)})
    end
  end

  def update_quantity(conn, %{"brand_id" => brand_id, "product_key" => key, "quantity" => qty}) do
    case Carts.set_quantity(conn.assigns.current_user_id, brand_id, key, qty) do
      {:ok, item} -> json(conn, %{success: true, item: item})
      {:ok} -> json(conn, %{success: true})
      {:error, :not_found} -> conn |> put_status(:not_found) |> json(%{success: false})
    end
  end

  def active(conn, _params) do
    json(conn, %{success: true, carts: Carts.list_active_carts(conn.assigns.current_user_id)})
  end
end
