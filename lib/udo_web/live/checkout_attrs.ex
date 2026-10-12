defmodule UdoWeb.CheckoutAttrs do
  @moduledoc """
  Web checkout → order attrs, from the user's cart for a store. Shared by
  `CheckoutLive` and `CheckoutCompleteLive` (the return page after a bank
  redirect), so both build exactly the same order and the same price.

  The money fields here are what the page shows; the server reprices the order
  (`Udo.Payments.Checkout.price/2`) before holding the card or placing it, with
  its own fees (`Checkout.fees/2`) and Stripe's tax for the chosen `delivery_mode` and `address_id`.
  """

  alias Udo.Money

  @doc """
  `fees`: `%{delivery_fee, service_fee, tip, address, address_id, mode, shown_tax_cents, tax_quote}`, as shown on the page.
  """
  def build(cart, brand_id, store_name, fees) do
    # The page's view of the lines; the server reprices them from the catalog
    # (`Udo.Payments.Checkout.from_server_cart/2`) through the same builder.
    lines = cart |> cart_items() |> Enum.map(&{&1, nil}) |> Udo.Carts.order_lines()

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
      # The address picked on the page; without one the server uses the default.
      "address_id" => Map.get(fees, :address_id),
      # The tax this page showed and its quote (Checkout.quote/3): the hold checks them.
      "shown_tax_cents" => Map.get(fees, :shown_tax_cents),
      "tax_quote" => Map.get(fees, :tax_quote),
      "items_snapshot" => lines,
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
      "address_id" => to_string(Map.get(fees, :address_id) || ""),
      "address" => String.slice(to_string(fees.address || ""), 0, 450)
    }
  end

  def fees_from_metadata(meta) do
    %{delivery_fee: meta["delivery_fee"], service_fee: meta["service_fee"], tip: meta["tip"], address: meta["address"],
      address_id: if(meta["address_id"] in [nil, ""], do: nil, else: meta["address_id"]), mode: meta["mode"] || "delivery"}
  end

  defp cart_items(%{items: items}) when is_list(items), do: items
  defp cart_items(_cart), do: []
end
