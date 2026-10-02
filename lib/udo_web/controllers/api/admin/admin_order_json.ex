defmodule UdoWeb.Admin.AdminOrderJSON do
  @doc """
  Renders all orders with brand and customer info.
  """
  def index(%{orders: orders}) do
    %{data: Enum.map(orders, &data/1)}
  end

  defp data(%{order: o} = row) do
    %{
      id: o.id,
      order_number: o.order_number,
      status: o.status,
      payment_status: o.payment_status,
      brand_id: o.brand_id,
      brand_name: o.brand_name,
      brand_type: row.brand_type,
      brand_logo: o.brand_logo_url || row.brand_logo,
      user_id: o.user_id,
      customer_first_name: row.customer_first_name,
      customer_last_name: row.customer_last_name,
      customer_name: row.customer_name,
      customer_email: row.customer_email,
      customer_phone: row.customer_phone,
      subtotal: to_number(o.subtotal),
      delivery_fee: to_number(o.delivery_fee),
      service_fee: to_number(o.service_fee),
      tax: to_number(o.tax),
      tip: to_number(o.tip),
      total_amount: to_number(o.total_amount),
      item_count: o.item_count,
      delivery_address: o.delivery_address,
      delivery_notes: o.delivery_notes,
      items_snapshot: o.items_snapshot,
      inserted_at: o.inserted_at,
      updated_at: o.updated_at
    }
  end

  # Jason can't encode Decimal in this project, so send money as floats
  defp to_number(%Decimal{} = d), do: Decimal.to_float(d)
  defp to_number(v), do: v
end
