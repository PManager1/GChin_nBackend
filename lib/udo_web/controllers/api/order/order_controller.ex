# lib/udo_web/controllers/api/order_controller.ex

defmodule UdoWeb.Api.OrderController do
  use UdoWeb, :controller

  alias UdoWeb.Api.ServiceAreaErrors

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

  @doc """
  POST /api/v1/orders. Accepts the iOS checkout payload (camelCase, see
  IC Food/Checkout.swift) or the web's snake_case order attrs. The service-area
  check runs inside Udo.Orders.create_order/3 before anything else.
  """
  def create(conn, order_params) do
    user = conn.assigns.current_user

    case Udo.Orders.create_order(user, to_order_attrs(order_params)) do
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

  # The iOS app sends restaurantId/items/total...; the web sends brand_id/items_snapshot/
  # total_amount. Map the iOS shape onto the Order fields; snake_case keys pass through.
  defp to_order_attrs(%{"restaurantId" => _} = p) do
    items = if is_list(p["items"]), do: p["items"], else: []

    %{
      "brand_id" => to_string(p["restaurantId"] || ""),
      "brand_name" => p["restaurantName"],
      "subtotal" => p["subtotal"],
      "delivery_fee" => p["deliveryFee"],
      "service_fee" => p["serviceFee"],
      "tax" => p["tax"],
      "tip" => p["tip"],
      "total_amount" => p["total"],
      "item_count" => Enum.reduce(items, 0, &(to_int(&1["quantity"]) + &2)),
      "items_snapshot" => items_snapshot(items),
      "delivery_address" => if(is_map(p["deliveryAddress"]), do: p["deliveryAddress"], else: %{}),
      "delivery_notes" => if(p["leaveAtDoor"] in [true, "true"], do: "Leave at door"),
      "address_id" => p["addressId"],
      "status" => "pending",
      # Stripe is not wired up in the app yet; nothing has been charged.
      "payment_status" => "unpaid"
    }
  end

  defp to_order_attrs(params), do: params

  defp items_snapshot(items) do
    lines = Enum.map(items, &item_line/1)
    info = Udo.Products.line_info(Enum.map(lines, & &1["product_id"]))
    Enum.map(lines, &Udo.Picking.Items.new_line(&1, Map.get(info, &1["product_id"], %{})))
  end

  defp item_line(item) when is_map(item) do
    %{
      "item_id" => item["itemId"],
      "product_id" => item["productId"] || item["itemId"],
      "name" => item["itemName"] || "Item",
      "price" => item["price"],
      "qty" => to_int(item["quantity"]),
      "note" => item["specialInstructions"] || "",
      "options" => item["selectedOptions"],
      "image_url" => item["imageURL"] || ""
    }
  end

  defp item_line(_item), do: %{"name" => "Item", "qty" => 1}

  defp to_int(n) when is_integer(n), do: n
  defp to_int(n) when is_float(n), do: round(n)

  defp to_int(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, _} -> i
      :error -> 1
    end
  end

  defp to_int(_n), do: 1

  defp render_reason(conn, reason) do
    if ServiceAreaErrors.handles?(reason) do
      ServiceAreaErrors.render(conn, reason)
    else
      conn
      |> put_status(:unprocessable_entity)
      |> json(%{error: "order_failed", message: "Could not place order. Please try again."})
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
