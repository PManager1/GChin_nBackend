defmodule Udo.Messages do
  @moduledoc """
  The Messages context for real-time customer and driver chat.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Messages.Message

  @pubsub Udo.PubSub

  # Every provider listens here. Later: narrow to providers who accepted the order.
  @providers_topic "provider_messages"

  def subscribe(order_id) do
    Phoenix.PubSub.subscribe(@pubsub, "order_messages:#{order_id}")
  end

  def subscribe_providers do
    Phoenix.PubSub.subscribe(@pubsub, @providers_topic)
  end

  def list_messages(order_id) do
    Message
    |> where([m], m.order_id == ^order_id)
    |> order_by([m], asc: m.inserted_at)
    |> Repo.all()
    |> Repo.preload([:sender, :recipient])
  end

  @doc "Latest messages across all orders, newest first (for the provider /chat inbox)."
  def list_recent_messages(limit \\ 200) do
    Message
    |> order_by([m], desc: m.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Repo.preload([:sender, :recipient])
  end

  def create_message(attrs) do
    %Message{}
    |> Message.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, message} ->
        message = Repo.preload(message, [:sender, :recipient])
        Phoenix.PubSub.broadcast(@pubsub, "order_messages:#{message.order_id}", {:new_message, message})
        Phoenix.PubSub.broadcast(@pubsub, @providers_topic, {:new_message, message})
        {:ok, message}

      error ->
        error
    end
  end

  @doc "Ephemeral \"is typing\" signal. Nothing is stored."
  def broadcast_typing(order_id, user_id, role) do
    event = {:typing, %{order_id: order_id, user_id: user_id, role: role}}
    Phoenix.PubSub.broadcast(@pubsub, "order_messages:#{order_id}", event)
    Phoenix.PubSub.broadcast(@pubsub, @providers_topic, event)
  end

  @doc "True when the user's profile has the provider flag or a \"provider\" role."
  def provider?(%{id: user_id}) do
    case Repo.get(Udo.Admin.AdminProfile, user_id) do
      nil ->
        false

      profile ->
        profile.is_provider == true or
          Enum.any?(profile.roles || [], &(String.downcase(&1) == "provider"))
    end
  end

  def provider?(_), do: false

  @doc """
  Server-side sender role, so clients can't claim to be a driver:
  the order's own customer is "customer" (even if they're also a provider), other providers are "driver".
  """
  def role_for(%{id: user_id}, order_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(order_id),
         %Udo.Orders.Order{user_id: ^user_id} <- Repo.get(Udo.Orders.Order, uuid) do
      "customer"
    else
      _ -> "driver"
    end
  end

  @doc """
  The order's customer or any provider may read/write its chat.
  Later: only providers who accepted the order.
  """
  def can_access_order?(%{id: user_id} = user, order_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(order_id),
         %Udo.Orders.Order{} = order <- Repo.get(Udo.Orders.Order, uuid) do
      order.user_id == user_id or provider?(user)
    else
      _ -> false
    end
  end

  def can_access_order?(_, _), do: false

  @doc """
  Provider inbox: one entry per order, newest activity first.
  Shared by the web /chat page and GET /api/v1/chat/threads.
  """
  def list_threads(limit \\ 200) do
    latest = list_recent_messages(limit) |> Enum.uniq_by(& &1.order_id)
    orders = load_orders(Enum.map(latest, & &1.order_id))
    Enum.map(latest, &thread_from(&1, orders[&1.order_id]))
  end

  @doc "Thread entry for one new message (loads its order)."
  def thread_for_message(message) do
    thread_from(message, load_orders([message.order_id])[message.order_id])
  end

  defp thread_from(message, order) do
    %{
      order_id: message.order_id,
      order_number: order && order.order_number,
      brand_name: order && order.brand_name,
      last_body: message.body,
      last_sender_role: message.sender_role,
      last_at: message.inserted_at
    }
  end

  defp load_orders([]), do: %{}

  defp load_orders(ids) do
    from(o in Udo.Orders.Order, where: o.id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end
end
