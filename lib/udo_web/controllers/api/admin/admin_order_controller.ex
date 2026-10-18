defmodule UdoWeb.Admin.AdminOrderController do
  use UdoWeb, :controller

  alias Udo.Admin.{AdminOrders, AdminUsers}

  plug :require_admin when action in [:update_status]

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

  @doc """
  PATCH /api/v1/admin/orders/:id/status  body: {"status": "in_transit", "notify": true, "reason": "…"}
  Moves the order through `Udo.Picking.admin_set_status/4` (same rules and payment
  steps as the apps, audited). `notify: false` skips the customer push.
  """
  def update_status(conn, %{"id" => id, "status" => status} = params) when is_binary(status) do
    opts = [notify: params["notify"] != false, reason: blank_to_nil(params["reason"])]

    case Udo.Picking.admin_set_status(id, status, conn.assigns.current_user, opts) do
      {:ok, order} ->
        json(conn, %{
          data: %{id: order.id, status: order.status, payment_status: order.payment_status, updated_at: order.updated_at}
        })

      {:error, reason} ->
        error(conn, reason)
    end
  end

  def update_status(conn, _params), do: error(conn, "status is required")

  defp require_admin(conn, _opts) do
    if AdminUsers.admin?(conn.assigns[:current_user]),
      do: conn,
      else: conn |> send_error(:forbidden, "Admins only") |> halt()
  end

  defp blank_to_nil(s) when is_binary(s), do: if(String.trim(s) == "", do: nil, else: s)
  defp blank_to_nil(_), do: nil

  defp error(conn, :not_found), do: send_error(conn, :not_found, "Order not found")

  defp error(conn, :use_admin_cancel),
    do: send_error(conn, :conflict, "Order is in progress; cancel it before deleting")

  defp error(conn, :has_money_records),
    do: send_error(conn, :conflict, "This order has money records. It can't be deleted.")

  defp error(conn, :not_charged_yet),
    do: send_error(conn, :conflict, "The card isn't charged yet (Stripe tax pending or the charge failed). Get it charged first, then cancel.")
  defp error(conn, :needs_shopper),
    do: send_error(conn, :conflict, "No shopper on this order; a shopper must claim it in the app first")

  defp error(conn, :unknown_status), do: send_error(conn, :unprocessable_entity, "Unknown status")

  defp error(conn, {:invalid_move, from, to}),
    do: send_error(conn, :unprocessable_entity, "Can't move an order from #{from} to #{to}")

  defp error(conn, :over_authorization),
    do: send_error(conn, :unprocessable_entity, "Final total is more than the card hold")

  defp error(conn, %Ecto.Changeset{} = cs),
    do: send_error(conn, :unprocessable_entity, inspect(Ecto.Changeset.traverse_errors(cs, &elem(&1, 0))))

  defp error(conn, reason) when is_binary(reason), do: send_error(conn, :unprocessable_entity, reason)
  defp error(conn, reason), do: send_error(conn, :unprocessable_entity, inspect(reason))

  defp send_error(conn, status, msg) do
    conn
    |> put_status(status)
    |> json(%{error: msg})
  end
end
