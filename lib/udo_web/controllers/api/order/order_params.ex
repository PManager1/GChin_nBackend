defmodule UdoWeb.Api.OrderParams do
  @moduledoc "Checkout request → order attrs, shared by POST /orders and POST /payments/intents."

  @doc """
  Order attrs from a checkout request. The iOS app sends restaurantId/items/total…;
  the web sends brand_id/items_snapshot/total_amount (snake_case passes through).
  Lines always go through `Items.new_line/2`, so both price the same way.
  """
  def from_request(%{"restaurantId" => _} = p) do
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
      "cart_id" => p["cartId"],
      # With a cartId the server prices the order from that saved cart, not from `items`.
      "cart_item_ids" => if(is_list(p["cartItemIds"]), do: p["cartItemIds"], else: nil),
      # App builds that show the server's total send serverPricing; older ones keep their own fees.
      "server_pricing" => p["serverPricing"] in [true, "true"],
      "delivery_mode" => if(p["deliveryMode"] == "pickup", do: "pickup", else: "delivery"),
      # The tax the app showed (from POST /payments/quote) and that quote's signed answer.
      # Builds without them worked tax out on the phone: the hold asks them to update.
      "shown_tax_cents" => p["shownTaxCents"],
      "tax_quote" => p["taxQuote"],
      "status" => "pending"
    }
  end

  def from_request(params) when is_map(params) do
    params
    |> Map.drop(["payment_status", "payment_intent_id", "paymentIntentId", "authorized_cents", "tax_details"])
    |> Map.update("items_snapshot", [], fn
      items when is_list(items) -> Enum.map(items, &new_line/1)
      _ -> []
    end)
  end

  # Web lines already have the snapshot shape (name/price/qty/product_id).
  defp new_line(item) when is_map(item) do
    item = Udo.Picking.Items.stringify(item)
    info = Udo.Products.line_info([item["product_id"]])
    Udo.Picking.Items.new_line(Map.drop(item, ["line_id", "unit_price", "line_total", "pick_status"]),
      Map.get(info, item["product_id"], %{}))
  end

  defp new_line(_item), do: Udo.Picking.Items.new_line(%{"name" => "Item", "qty" => 1})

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
end
