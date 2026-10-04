defmodule UdoWeb.ChatChannel do
  @moduledoc """
  Live order chat for native apps. Relays the same Udo.Messages PubSub events
  the web LiveViews use, so web and app stay in sync.

    "chat:inbox"         providers: every order's messages + typing
    "chat:order:<id>"    one order (its customer or a provider)
  """
  use Phoenix.Channel

  alias Udo.Messages
  alias UdoWeb.Api.MessageJSON

  @impl true
  def join("chat:inbox", _payload, socket) do
    if Messages.provider?(socket.assigns.current_user) do
      Messages.subscribe_providers()
      {:ok, socket}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  def join("chat:order:" <> order_id, _payload, socket) do
    if Messages.can_access_order?(socket.assigns.current_user, order_id) do
      Messages.subscribe(order_id)
      {:ok, socket}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  # Client → server

  @impl true
  def handle_in("send", %{"order_id" => order_id, "body" => body}, socket) do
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
               "body" => body
             }) do
          # The message itself also arrives as a "new_message" push.
          {:ok, message} -> {:reply, {:ok, MessageJSON.show(%{message: message})}, socket}
          {:error, _changeset} -> {:reply, {:error, %{reason: "invalid"}}, socket}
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

  # PubSub → client

  @impl true
  def handle_info({:new_message, message}, socket) do
    push(socket, "new_message", MessageJSON.show(%{message: message}).data)
    {:noreply, socket}
  end

  def handle_info({:typing, %{user_id: user_id} = typing}, socket) do
    if user_id != socket.assigns.current_user.id, do: push(socket, "typing", typing)
    {:noreply, socket}
  end
end
