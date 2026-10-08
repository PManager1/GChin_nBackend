defmodule UdoWeb.CheckoutAttrs do
  @moduledoc """
  Web checkout → order attrs, from the user's cart for a store. Shared by
  `CheckoutLive` and `CheckoutCompleteLive` (the return page after a bank
  redirect), so both build exactly the same order and the same price.

  The money fields here are what the page shows; the server reprices the order
  (`Udo.Payments.Checkout.priced/1`) before holding the card or placing it, with
  its own fees (`server_pricing`) for the chosen `delivery_mode`.
  """

  alias Udo.Money
  alias Udo.Picking.Items

  @doc """
  `fees`: `%{delivery_fee, service_fee, tip, address, mode}`, as shown on the page.
  """
  def build(cart, brand_id, store_name, fees) do
    lines = Enum.map(cart_items(cart), &line/1)
    info = Udo.Products.line_info(Enum.map(lines, & &1["product_id"]))

    %{
      "brand_id" => to_string(brand_id || "store"),
      "brand_name" => store_name,
      "cart_id" => cart && to_string(cart.id),
      # The lines this order takes out of the cart once it's placed.
      "cart_item_ids" => cart |> cart_items() |> Enum.map(&Map.get(&1, :id)) |> Enum.reject(&is_nil/1),
      "delivery_fee" => Money.new(fees.delivery_fee),
      "service_fee" => Money.new(fees.service_fee),
      "tip" => Money.new(fees.tip),
      "server_pricing" => true,
      "delivery_mode" => Map.get(fees, :mode) || "delivery",
      "item_count" => lines |> Enum.map(& &1["qty"]) |> Enum.sum(),
      "delivery_address" => %{"street" => fees.address},
      "items_snapshot" => Enum.map(lines, &Items.new_line(&1, Map.get(info, &1["product_id"], %{}))),
      "status" => "pending"
    }
  end

  @doc "The page's fees, kept on the card hold so a bank redirect can rebuild the order."
  def fees_metadata(fees) do
    %{
      "delivery_fee" => Money.to_string(fees.delivery_fee),
      "service_fee" => Money.to_string(fees.service_fee),
      "tip" => Money.to_string(fees.tip),
      "mode" => Map.get(fees, :mode) || "delivery",
      "address" => String.slice(to_string(fees.address || ""), 0, 450)
    }
  end

  def fees_from_metadata(meta) do
    %{delivery_fee: meta["delivery_fee"], service_fee: meta["service_fee"], tip: meta["tip"], address: meta["address"],
      mode: meta["mode"] || "delivery"}
  end

  defp cart_items(%{items: items}) when is_list(items), do: items
  defp cart_items(_cart), do: []

  defp line(item) do
    %{
      "product_id" => Map.get(item, :product_id),
      "name" => Map.get(item, :name) || "Item",
      "price" => Map.get(item, :price) || 0,
      "qty" => Map.get(item, :quantity) || 1,
      "image_url" => Map.get(item, :image_url) || "",
      "note" => "",
      "description" => Map.get(item, :description) || ""
    }
  end
end
