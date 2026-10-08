defmodule UdoWeb.CartChannel do
  @moduledoc """
  Live saved-cart changes for the apps: `"cart:<user_id>"`, only the signed-in
  user's own topic. Every cart write (web, app, checkout, reorder) is announced as
  `"cart_updated"` with `%{brand_id}`; the app then re-reads that cart over REST.
  The push carries no cart data, so it can never be stale or out of order.

  PubSub doesn't replay: an app re-reads its cart after every (re)join too.
  """
  use Phoenix.Channel

  @impl true
  def join("cart:" <> user_id, _payload, socket) do
    user = socket.assigns.current_user

    # Ids are UUID strings; compare as text, exactly as the app builds the topic.
    if user_id == to_string(user.id) do
      Udo.Carts.subscribe(user.id)
      {:ok, socket}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  @impl true
  def handle_info({:cart_updated, brand_id}, socket) do
    push(socket, "cart_updated", %{brand_id: brand_id})
    {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}
end
