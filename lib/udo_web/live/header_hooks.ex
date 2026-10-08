defmodule UdoWeb.HeaderHooks do
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2]

  # Pages that ALSO react to these messages (they keep their own handler)
  @page_listeners %{
    cart_updated: [UdoWeb.CheckoutLive, UdoWeb.GStoreLive, UdoWeb.GStore.CategoryLive, UdoWeb.StoreLive],
    address_selected: [UdoWeb.CheckoutLive, UdoWeb.ProfileLive]
  }

  def on_mount(:default, _params, _session, socket) do
    user = socket.assigns[:current_user]
    if connected?(socket) && user, do: Udo.Carts.subscribe(user.id)

    socket =
      socket
      |> assign(current_address: user && Udo.Addresses.default_address_display(user.id))
      |> refresh_cart_count()
      |> attach_hook(:header_messages, :handle_info, &handle_header_info/2)

    {:cont, socket}
  end



  # Any cart write (this page, another tab, the apps) refreshes the header count
  # and the drawer's lines; pages listed above also update their item cards.
  defp handle_header_info({:cart_updated, _brand_id}, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", refresh: true)
    send_update(UdoWeb.CartComponent, id: "cart-sidebar", refresh: true)
    pass_to_page(:cart_updated, refresh_cart_count(socket))
  end


  defp handle_header_info({:address_selected, %{display: display}}, socket) do
    pass_to_page(:address_selected, assign(socket, current_address: display))
  end

  defp handle_header_info(_msg, socket), do: {:cont, socket}

  # defp refresh_cart_count(socket) do
    # ⬇ CUT the body of HomeLive's {:cart_updated, _brand_id} handler (line 109)
    #   and paste it here. Change the last line so it returns just `socket`
    #   instead of `{:noreply, socket}`.
  # end


  defp refresh_cart_count(socket) do
    user_id = socket.assigns[:current_user] && socket.assigns.current_user.id
    cart_count = (user_id && Udo.Carts.total_count(user_id)) || 0
    assign(socket, cart_count: cart_count)
  end

  defp pass_to_page(key, socket) do
    if socket.view in Map.get(@page_listeners, key, []),
      do: {:cont, socket},
      else: {:halt, socket}
  end
end


# Then the router needs only one line:


# live_session :default, on_mount: [UdoWeb.HeaderHooks] do


# 1) Yes, the same approach works for the other header components. It only matters for messages sent with send(self(), ...), though:

# Schedule Delivery doesn't need it anymore. After our last change it uses send_update straight to the header, so no page ever receives a message from it.
# Select Address does. Your address handler still has send(self(), {:address_selected, ...}), so every page currently needs a handler for it too.
# Cart needs it, as we covered.
