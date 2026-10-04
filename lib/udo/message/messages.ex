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
end
