# lib/udo_web/controllers/api/order_controller.ex

defmodule UdoWeb.Api.OrderController do
  use UdoWeb, :controller

  alias Udo.Orders.Reorder
  alias Udo.Payments.Checkout
  alias UdoWeb.Api.{OrderParams, PaymentErrors, ServiceAreaErrors}

  @doc """
  GET /api/v1/orders?limit=&before=  Newest first, `limit` up to 100 (default 50).
  `next_cursor` goes in `before` for the next page; null on the last one.
  """
  def index(conn, params) do
    case Udo.Orders.page_user_orders(conn.assigns.current_user.id, limit: params["limit"], before: params["before"]) do
      {:ok, orders, next_cursor} ->
        render(conn, :index, orders: orders, next_cursor: next_cursor, reorderable: Reorder.reorderable_ids(orders))

      {:error, :bad_cursor} ->
        conn |> put_status(:bad_request) |> render(:error, message: "Invalid cursor")
    end
  end

  def show(conn, %{"id" => id}) do
    case Udo.Orders.get_user_order(conn.assigns.current_user.id, id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> render(:error, message: "Order not found")

      order ->
        render(conn, :show, order: order, reorderable: Reorder.reorderable_ids([order]))
    end
  end

  @doc """
  POST /api/v1/orders/:id/reorder  The order rebuilt as cart lines with today's
  catalog (`Udo.Orders.Reorder`). Nothing is saved: the app fills its own cart
  and asks before replacing one. `messages` are ready to show.
  """
  def reorder(conn, %{"id" => id}) do
    case Reorder.build(conn.assigns.current_user, id) do
      {:ok, result} ->
        render(conn, :reorder, result: result, messages: Reorder.summary_text(result))

      {:error, reason} ->
        status =
          case reason do
            :not_found -> :not_found
            :store_unavailable -> :conflict
            _ -> :unprocessable_entity
          end

        conn |> put_status(status) |> json(%{success: false, error: to_string(reason), message: Reorder.error_text(reason)})
    end
  end

  @doc """
  POST /api/v1/orders. Accepts the iOS checkout payload (camelCase, see
  IC Food/Checkout.swift) or the web's snake_case order attrs, plus the
  `paymentIntentId` held through `POST /api/v1/payments/intents`. The order is
  placed only for a held card (`Udo.Payments.Checkout.place_order/3`); repeating
  the call with the same intent returns the same order. The service-area check
  runs inside Udo.Orders.create_order/3 before anything else.
  """
  def create(conn, order_params) do
    user = conn.assigns.current_user
    intent_id = order_params["paymentIntentId"] || order_params["payment_intent_id"]

    case Checkout.place_order(user, OrderParams.from_request(order_params), intent_id) do
      {:ok, order} ->
        conn
        |> put_status(:created)
        |> render(:show, order: order)

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:error, changeset: changeset)

      # Service-area and payment errors are atoms/tuples; always answer with JSON
      # so old app builds never see a 500.
      {:error, reason} ->
        render_reason(conn, reason)
    end
  end

  @doc """
  POST /api/v1/orders/check-address — validates the delivery address (optional
  "address_id", else the default address) before the app shows payment.
  """
  def check_address(conn, params) do
    case Udo.Orders.check_delivery_address(conn.assigns.current_user, params) do
      {:ok, location} -> json(conn, %{ok: true, addressId: location.address_id})
      {:error, reason} -> render_reason(conn, reason)
    end
  end

  @doc """
  POST /api/v1/orders/:id/items/:line_id/review  {"action": "approve" | "remove"}
  The customer's answer to a proposed replacement. Answers with the order as
  the customer sees it; a late or already-decided answer is a 409 with the
  current order (an unanswered replacement past its deadline is removed).
  """
  def review(conn, %{"id" => id, "line_id" => line_id, "action" => action}) when action in ["approve", "remove"] do
    user = conn.assigns.current_user

    case Udo.Picking.review(id, user, line_id, String.to_existing_atom(action)) do
      {:ok, order} ->
        json(conn, %{data: UdoWeb.Api.PickingJSON.order(order, :customer)})

      {:error, {:expired, order}} ->
        conn |> put_status(:conflict) |> json(%{error: "expired", data: UdoWeb.Api.PickingJSON.order(order, :customer)})

      {:error, {:decided, _item}} ->
        current = Udo.Orders.get_user_order(user.id, id)
        conn |> put_status(:conflict) |> json(%{error: "already_decided", data: current && UdoWeb.Api.PickingJSON.order(current, :customer)})

      {:error, :forbidden} ->
        conn |> put_status(:not_found) |> json(%{error: "not_found"})

      {:error, reason} when reason in [:not_found, :line_not_found] ->
        conn |> put_status(:not_found) |> json(%{error: "not_found"})

      {:error, :over_authorization} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "over_authorization"})
    end
  end

  def review(conn, _params), do: conn |> put_status(:unprocessable_entity) |> json(%{error: "invalid_action"})

  @doc """
  POST /api/v1/orders/:id/cancel  {"reason": optional}
  The customer cancels. Allowed until the shopper puts something in the cart;
  after that it's a 409 with `cancel_route` ("message_shopper" or "support").
  The card hold is released. Answers with the order as the customer sees it.
  """
  def cancel(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    case Udo.Picking.customer_cancel(id, user) do
      {:ok, order} ->
        json(conn, %{data: UdoWeb.Api.PickingJSON.order(order, :customer)})

      {:error, {:cannot_cancel, route}} ->
        current = Udo.Orders.get_user_order(user.id, id)

        conn
        |> put_status(:conflict)
        |> json(%{error: "cannot_cancel", cancel_route: route, data: current && UdoWeb.Api.PickingJSON.order(current, :customer)})

      {:error, _reason} ->
        conn |> put_status(:not_found) |> json(%{error: "not_found"})
    end
  end

  defp render_reason(conn, reason) do
    cond do
      ServiceAreaErrors.handles?(reason) -> ServiceAreaErrors.render(conn, reason)
      PaymentErrors.handles?(reason) -> PaymentErrors.render(conn, reason)
      true -> order_failed(conn)
    end
  end

  defp order_failed(conn) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "order_failed", message: "Could not place order. Please try again."})
  end

end


# lib/udo/orders.ex

# defmodule Udo.Orders do
#   import Ecto.Query
#   alias Udo.Repo
#   alias Udo.Orders.Order

#   def list_user_orders(user_id) do
#     Order
#     |> where([o], o.user_id == ^user_id)
#     |> order_by([o], desc: o.inserted_at)
#     |> Repo.all()
#   end

#   def get_user_order(user_id, order_id) do
#     Order
#     |> where([o], o.user_id == ^user_id and o.id == ^order_id)
#     |> Repo.one()
#   end

#   def create_order(user, attrs) do
#     %Order{}
#     |> Order.changeset(Map.put(attrs, "user_id", user.id))
#     |> Repo.insert()
#   end
# end
