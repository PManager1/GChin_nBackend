# defmodule UdoWeb.HeaderHooks do
#   import Phoenix.LiveView

#   # Pages that ALSO need to react to a message (they keep their own handle_info).
#   # Every other page never sees these messages.
#   @page_listeners %{
#     cart_updated: [UdoWeb.CheckoutLive],
#     address_selected: [UdoWeb.HomeLive, UdoWeb.CheckoutLive]
#   }

#   def on_mount(:default, _params, _session, socket) do
#     {:cont, attach_hook(socket, :header_messages, :handle_info, &handle_header_info/2)}
#   end

#   # Cart
#   defp handle_header_info({:cart_updated, brand_id}, socket) do
#     send_update(UdoWeb.HeaderComponent, id: "global-header", cart_updated: brand_id)
#     pass_to_page(:cart_updated, socket)
#   end

#   # Address
#   defp handle_header_info({:address_selected, %{display: display}}, socket) do
#     send_update(UdoWeb.HeaderComponent, id: "global-header", current_address: display)
#     pass_to_page(:address_selected, socket)
#   end

#   # Anything else belongs to the page itself
#   defp handle_header_info(_msg, socket), do: {:cont, socket}

#   defp pass_to_page(key, socket) do
#     if socket.view in Map.get(@page_listeners, key, []),
#       do: {:cont, socket},
#       else: {:halt, socket}
#   end
# end


# Then the router needs only one line:


# live_session :default, on_mount: [UdoWeb.HeaderHooks] do


# 1) Yes, the same approach works for the other header components. It only matters for messages sent with send(self(), ...), though:

# Schedule Delivery doesn't need it anymore. After our last change it uses send_update straight to the header, so no page ever receives a message from it.
# Select Address does. Your address handler still has send(self(), {:address_selected, ...}), so every page currently needs a handler for it too.
# Cart needs it, as we covered.
