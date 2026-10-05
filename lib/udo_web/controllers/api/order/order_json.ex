defmodule UdoWeb.Api.OrderJSON do
  def index(%{orders: orders}) do
    %{
      success: true,
      data: for(order <- orders, do: data(order))
    }
  end

  # id/orderNumber are also top-level because the iOS checkout reads them there.
  def show(%{order: order}) do
    %{
      success: true,
      id: order.id,
      orderNumber: order.order_number,
      data: data(order)
    }
  end

  def error(%{message: message}) do
    %{success: false, message: message}
  end

  def error(%{changeset: changeset}) do
    %{
      success: false,
      errors: Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
        Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
          to_string(Map.get(opts, String.to_existing_atom(key), key))
        end)
      end)
    }
  end

  defp data(order) do
    %{
      id: order.id,
      order_number: order.order_number,
      brand_id: order.brand_id,
      status: order.status,
      payment_status: order.payment_status,
      subtotal: order.subtotal,
      delivery_fee: order.delivery_fee,
      service_fee: order.service_fee,
      tax: order.tax,
      tip: order.tip,
      total_amount: order.total_amount,
      item_count: order.item_count,
      delivery_address: order.delivery_address,
      items_snapshot: order.items_snapshot,
      delivery_notes: order.delivery_notes,
      inserted_at: order.inserted_at
    }
  end
end
