defmodule UdoWeb.ChatChannel do
  @moduledoc """
  Live order chat for native apps. Relays the same Udo.Messages PubSub events
  the web LiveViews use, so web and app stay in sync.

    "chat:inbox"         providers: unclaimed orders + orders they claimed
    "chat:order:<id>"    one order (its customer, its shopper, or any provider while unclaimed)

  Access follows `Udo.Messages.chat_role/2`. When someone claims the order, a
  provider who had its chat open gets `"access_ended"` (`reason: "claimed"`)
  and the channel closes; every event is also re-checked before it's pushed.

  Client → server: `"send"` (`order_id`, `body`, optional `line_id`),
  `"typing"` (`order_id`), `"read"` (`order_id`).
  Server → client: `"new_message"`, `"typing"`, `"read"` (`order_id`, `reader_id`, `at`),
  `"played"` (`order_id`, `message_id`, `at`: a voice message was played),
  `"chat_closed"` (`order_id`, `state`: the order ended, hide the input).
  """
  use Phoenix.Channel

  alias Udo.Messages
  alias UdoWeb.Api.MessageJSON

  @impl true
  def join("chat:inbox", _payload, socket) do
    user = socket.assigns.current_user

    if Messages.provider?(user) do
      Messages.subscribe_providers(user)
      {:ok, assign(socket, :order_id, nil)}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  def join("chat:order:" <> order_id, _payload, socket) do
    if Messages.can_access_order?(socket.assigns.current_user, order_id) do
      Messages.subscribe(order_id)
      {:ok, assign(socket, :order_id, order_id)}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  # Client → server

  @impl true
  def handle_in("send", %{"order_id" => order_id, "body" => body} = payload, socket) do
    user = socket.assigns.current_user
    body = String.trim(body || "")

    cond do
      body == "" ->
        {:reply, {:error, %{reason: "empty"}}, socket}

      not Messages.can_access_order?(user, order_id) ->
        {:reply, {:error, %{reason: "unauthorized"}}, socket}

      true ->
        case Messages.create_message(%{
               "order_id" => order_id,
               "sender_id" => user.id,
               "sender_role" => Messages.role_for(user, order_id),
               "body" => body,
               "line_id" => payload["line_id"]
             }) do
          # The message itself also arrives as a "new_message" push.
          {:ok, message} -> {:reply, {:ok, MessageJSON.show(%{message: message})}, socket}
          {:error, :chat_closed} -> {:reply, {:error, %{reason: "chat_closed"}}, socket}
          {:error, _} -> {:reply, {:error, %{reason: "invalid"}}, socket}
        end
    end
  end

  def handle_in("typing", %{"order_id" => order_id}, socket) do
    user = socket.assigns.current_user

    if Messages.can_access_order?(user, order_id) do
      Messages.broadcast_typing(order_id, user.id, Messages.role_for(user, order_id))
    end

    {:noreply, socket}
  end

  def handle_in("read", %{"order_id" => order_id}, socket) do
    user = socket.assigns.current_user

    if Messages.can_access_order?(user, order_id) do
      {:reply, {:ok, %{marked: Messages.mark_read(order_id, user)}}, socket}
    else
      {:reply, {:error, %{reason: "unauthorized"}}, socket}
    end
  end

  # PubSub → client

  @impl true
  def handle_info({:chat_revoke, order_id}, %{assigns: %{order_id: order_id}} = socket) do
    if allowed?(socket) do
      {:noreply, socket}
    else
      push(socket, "access_ended", %{order_id: order_id, reason: "claimed"})
      {:stop, :normal, socket}
    end
  end

  # The inbox hears about every claim; it already stops getting that order's events.
  def handle_info({:chat_revoke, _order_id}, socket), do: {:noreply, socket}

  def handle_info({:new_message, message}, socket) do
    if allowed?(socket), do: push(socket, "new_message", MessageJSON.show(%{message: message}).data)
    {:noreply, socket}
  end

  def handle_info({:typing, %{user_id: user_id} = typing}, socket) do
    if user_id != socket.assigns.current_user.id and allowed?(socket), do: push(socket, "typing", typing)
    {:noreply, socket}
  end

  def handle_info({:read, %{reader_id: reader_id} = read}, socket) do
    if reader_id != socket.assigns.current_user.id and allowed?(socket), do: push(socket, "read", read)
    {:noreply, socket}
  end

  def handle_info({:played, played}, socket) do
    if allowed?(socket), do: push(socket, "played", played)
    {:noreply, socket}
  end

  def handle_info({:chat_closed, closed}, socket) do
    if allowed?(socket), do: push(socket, "chat_closed", closed)
    {:noreply, socket}
  end

  # One order's chat: re-checked per event, so a claim never leaks a message
  # in the moment before "access_ended". The inbox only subscribes to topics it may see.
  defp allowed?(%{assigns: %{order_id: nil}}), do: true
  defp allowed?(socket), do: Messages.can_access_order?(socket.assigns.current_user, socket.assigns.order_id)
end
