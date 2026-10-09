defmodule UdoWeb.UserSocket do
  use Phoenix.Socket

  # Native apps (IP) connect here for live chat.
  channel "chat:*", UdoWeb.ChatChannel
  # Live picking: worker app and customer tracking screen.
  channel "order:*", UdoWeb.OrderChannel
  # New-order offers for online workers (IP/AP popup): "offers:lobby".
  channel "offers:*", UdoWeb.OrderChannel
  # Saved-cart changes, so the apps show web (and other device) edits live.
  channel "cart:*", UdoWeb.CartChannel

  # The session token comes in an `x-auth-token` header (not the URL, so it stays out of logs).
  # Same token and lookup as the ApiAuth plug's Bearer header.
  @impl true
  def connect(_params, socket, connect_info) do
    with {_, token} <- List.keyfind(connect_info[:x_headers] || [], "x-auth-token", 0),
         %Udo.Accounts.User{} = user <- Udo.Accounts.get_user_by_session_token(token) do
      {:ok, assign(socket, :current_user, user)}
    else
      _ -> :error
    end
  end

  # Lets logout close this user's sockets: UdoWeb.Endpoint.broadcast(id, "disconnect", %{})
  @impl true
  def id(socket), do: "user_socket:#{socket.assigns.current_user.id}"
end
