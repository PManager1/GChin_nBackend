defmodule Udo.Messages do
  @moduledoc """
  The Messages context for real-time customer and driver chat.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Messages.Message

  @pubsub Udo.PubSub

  def subscribe(order_id) do
    Phoenix.PubSub.subscribe(@pubsub, "order_messages:#{order_id}")
  end

  def list_messages(order_id) do
    Message
    |> where([m], m.order_id == ^order_id)
    |> order_by([m], asc: m.inserted_at)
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
        {:ok, message}

      error ->
        error
    end
  end
end
