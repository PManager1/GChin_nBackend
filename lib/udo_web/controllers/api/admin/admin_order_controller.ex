defmodule UdoWeb.Admin.AdminOrderController do
  use UdoWeb, :controller

  alias Udo.Admin.AdminOrders

  @doc """
  GET /api/v1/admin/orders
  Returns every order in the system (all users), newest first.
  """
  def index(conn, _params) do
    render(conn, :index, orders: AdminOrders.list_orders())
  end

  @doc """
  DELETE /api/v1/admin/orders/:id
  Permanently removes the order and its messages.
  """
  def delete(conn, %{"id" => id}) do
    case AdminOrders.delete_order(id) do
      :ok -> json(conn, %{ok: true})
      {:error, reason} -> error(conn, reason)
    end
  end

  defp error(conn, :not_found), do: send_error(conn, :not_found, "Order not found")

  defp error(conn, :use_admin_cancel),
    do: send_error(conn, :conflict, "Order is in progress; cancel it before deleting")
  defp error(conn, reason) when is_binary(reason), do: send_error(conn, :unprocessable_entity, reason)
  defp error(conn, reason), do: send_error(conn, :unprocessable_entity, inspect(reason))

  defp send_error(conn, status, msg) do
    conn
    |> put_status(status)
    |> json(%{error: msg})
  end
end
