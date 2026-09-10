# lib/udo_web/controllers/api/order_controller.ex

defmodule UdoWeb.Api.OrderController do
  use UdoWeb, :controller

  def index(conn, _params) do
    orders = Udo.Orders.list_user_orders(conn.assigns.current_user.id)
    render(conn, :index, orders: orders)
  end

  def show(conn, %{"id" => id}) do
    case Udo.Orders.get_user_order(conn.assigns.current_user.id, id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> render(:error, message: "Order not found")

      order ->
        render(conn, :show, order: order)
    end
  end

  def create(conn, order_params) do
    user = conn.assigns.current_user

    case Udo.Orders.create_order(user, order_params) do
      {:ok, order} ->
        conn
        |> put_status(:created)
        |> render(:show, order: order)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:error, changeset: changeset)
    end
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
