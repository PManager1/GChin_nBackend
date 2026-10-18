defmodule UdoWeb.Api.OrderJSON do
  def index(%{orders: orders} = assigns) do
    reorderable = Map.get(assigns, :reorderable, MapSet.new())

    %{
      success: true,
      data: for(order <- orders, do: data(order, reorderable)),
      next_cursor: Map.get(assigns, :next_cursor)
    }
  end

  # id/orderNumber are also top-level because the iOS checkout reads them there.
  def show(%{order: order} = assigns) do
    %{
      success: true,
      id: order.id,
      orderNumber: order.order_number,
      data: data(order, Map.get(assigns, :reorderable, MapSet.new()))
    }
  end

  @doc "POST /orders/:id/reorder: cart lines in the apps' cart shape, plus what changed."
  def reorder(%{result: r, messages: messages}) do
    %{
      success: true,
      brand_id: r.brand_id,
      brand_name: r.brand_name,
      brand_logo_url: r.brand_logo_url,
      items:
        for line <- r.lines do
          %{
            itemId: line.store_product_id,
            productId: line.product_id,
            name: line.name,
            description: line.description || "",
            price: Udo.Money.to_string(line.price),
            quantity: line.quantity,
            imageURL: line.image_url || "",
            soldByWeight: line.sold_by_weight,
            unit: line.unit
          }
        end,
      skipped: r.skipped,
      repriced: r.repriced,
      substituted: r.substituted,
      matchedByName: r.matched_by_name,
      messages: messages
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

  defp data(order, reorderable) do
    %{
      id: order.id,
      order_number: order.order_number,
      brand_id: order.brand_id,
      brand_name: order.brand_name,
      brand_logo_url: order.brand_logo_url,
      status: order.status,
      cancelled_at: order.cancelled_at,
      can_reorder: MapSet.member?(reorderable, order.id),
      payment_status: order.payment_status,
      subtotal: order.subtotal,
      delivery_fee: order.delivery_fee,
      service_fee: order.service_fee,
      tax: order.tax,
      # Picked, but Stripe Tax hasn't answered yet: the app shows "Being finalized", not the tax.
      tax_pending: Udo.Picking.tax_pending?(order),
      tip: order.tip,
      total_amount: order.total_amount,
      item_count: order.item_count,
      delivery_address: order.delivery_address,
      items_snapshot: order.items_snapshot,
      delivery_notes: order.delivery_notes,
      inserted_at: order.inserted_at,
      # Live picking (new clients); old clients ignore these.
      rev: order.rev,
      estimated_total: order.estimated_total,
      can_cancel: Udo.Picking.can_cancel?(order),
      cancel_route: Udo.Picking.cancel_route(order),
      cancel_blocked_reason: Udo.Picking.cancel_blocked_reason(order),
      shopper_state: Udo.Picking.shopper_state(order),
      # Proof of delivery (the no-photo reason is admin only)
      delivery_photo_url: Udo.Upload.UploadImage.signed_photo_url(order.delivery_photo_url),
      delivery_proof_note: order.delivery_proof_note
    }
  end
end
