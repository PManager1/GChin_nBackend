defmodule UdoWeb.Api.CartJSON do
  @moduledoc """
  A store's saved cart for the apps: the same lines, prices and totals the web
  drawer shows (`Udo.Carts.calculate_summary/1`). Money is a two-decimal string.
  `server_cart` false means the app keeps this store's cart on the phone.
  """

  alias Udo.{Carts, Money}

  # A sign-in merge also lists the phone's lines it couldn't add.
  def show(%{cart: cart, brand_id: brand_id, server_cart: server_cart, skipped: skipped}) do
    %{success: true, cart: cart(cart, brand_id, server_cart), skipped: skipped}
  end

  def show(%{cart: cart, brand_id: brand_id, server_cart: server_cart}) do
    %{success: true, cart: cart(cart, brand_id, server_cart)}
  end

  defp cart(cart, brand_id, server_cart) do
    unavailable = if server_cart, do: Carts.unavailable_ids(cart), else: MapSet.new()
    summary = Carts.calculate_summary(cart)

    %{
      id: cart && cart.id,
      brand_id: brand_id,
      brand_name: cart && cart.brand_name,
      brand_logo_url: cart && cart.brand_logo_url,
      server_cart: server_cart,
      items: for(item <- (cart && cart.items) || [], do: item(item, unavailable)),
      summary: %{
        item_count: summary.item_count,
        subtotal: Money.to_string(summary.subtotal),
        delivery_fee: Money.to_string(summary.delivery_fee),
        # Pickup vs delivery is chosen at checkout; the order's fee is final.
        delivery_is_estimate: true,
        service_fee: Money.to_string(summary.service_fee),
        # Tax comes from Stripe at checkout. Old app builds can't read a missing (null) tax,
        # so they get "0.00"; new builds see `tax_pending` and show "Tax calculated at checkout".
        tax: "0.00",
        tax_pending: true,
        total: Money.to_string(summary.total)
      }
    }
  end

  defp item(item, unavailable) do
    %{
      id: item.id,
      product_key: item.product_key,
      product_id: item.product_id,
      name: item.name,
      description: item.description,
      price: Money.to_string(item.price),
      image_url: item.image_url,
      quantity: item.quantity,
      available: not MapSet.member?(unavailable, item.id)
    }
  end
end
