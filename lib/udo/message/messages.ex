defmodule Udo.Messages do
  @moduledoc """
  The Messages context for real-time customer and driver chat.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Messages.Message
  alias Udo.Orders.Order
  alias Udo.Upload.UploadImage

  @pubsub Udo.PubSub

  # Chat images: R2 folder, per-chat cap, per-sender rate limit, accepted files.
  @image_folder "messages"
  @image_limit 100
  @image_rate_limit 10
  @image_rate_window_s 60
  @image_max_bytes 8_000_000
  @image_types ["image/jpeg", "image/png", "image/heic", "image/heif", "image/webp"]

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
    |> Repo.preload([:recipient, sender: :profile])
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
      {:ok, message} -> {:ok, broadcast_new(message)}
      error -> error
    end
  end

  def image_limit, do: @image_limit

  @doc """
  First names for the chat header: each side sees the other's name, then the order number.
  There's no assigned driver yet, so the driver is whoever last replied as "driver".
  """
  def chat_names(%Order{} = order) do
    last_driver_message =
      from(m in Message,
        where: m.order_id == ^order.id and m.sender_role == "driver",
        order_by: [desc: m.inserted_at],
        limit: 1,
        preload: [sender: :profile]
      )
      |> Repo.one()

    %{
      order_number: order.order_number,
      customer_id: order.user_id,
      customer_name: display_name(Repo.get(Udo.Accounts.Profile, order.user_id)),
      driver_name: last_driver_message && sender_name(last_driver_message)
    }
  end

  @doc "The sender's first name (needs `sender: :profile` preloaded), or nil."
  def sender_name(%Message{sender: %{profile: %Udo.Accounts.Profile{} = profile}}),
    do: display_name(profile)

  def sender_name(_message), do: nil

  # First name only ("Dana - UDO-A1B2C3").
  defp display_name(%Udo.Accounts.Profile{first_name: first}) when is_binary(first) do
    case String.trim(first) do
      "" -> nil
      name -> name
    end
  end

  defp display_name(_), do: nil

  @doc "Number of image messages in an order's chat."
  def count_images(order_id) do
    Message
    |> where([m], m.order_id == ^order_id and not is_nil(m.image_url))
    |> Repo.aggregate(:count)
  end

  @doc "Number of images this user sent in the last `seconds` (rate limit)."
  def recent_image_count(sender_id, seconds) do
    since = DateTime.add(DateTime.utc_now(), -seconds, :second)

    Message
    |> where(
      [m],
      m.sender_id == ^sender_id and not is_nil(m.image_url) and m.inserted_at >= ^since
    )
    |> Repo.aggregate(:count)
  end

  @doc """
  Uploads a chat image to R2 as "messages/<order_number>_<unix_ms>.<ext>" and saves it as a message.

  `attrs` may hold "body" (caption), "recipient_id", and "sender_lat" / "sender_lng" /
  "sender_accuracy_m" (where the sender was, for audits).

  Returns {:ok, message, image_count} (images in the chat, including this one) or {:error, reason}, where reason is
  :rate_limited, :image_limit_reached, an upload error, or a changeset.
  """
  def create_image_message(user, %Order{} = order, upload, attrs \\ %{}) do
    with :ok <- check_image_rate(user.id),
         :ok <- check_image_limit(order.id),
         {:ok, url} <- upload_chat_image(order, upload) do
      message_attrs =
        attrs
        |> Map.take(["body", "recipient_id", "sender_lat", "sender_lng", "sender_accuracy_m"])
        |> Map.merge(%{
          "order_id" => order.id,
          "sender_id" => user.id,
          "sender_role" => role_for(user, order.id),
          "image_url" => url
        })

      case insert_image_message(order.id, message_attrs) do
        {:ok, {message, count}} ->
          {:ok, broadcast_new(message), count}

        {:error, reason} ->
          # Don't leave the file behind if the message wasn't saved.
          UploadImage.delete_url(url)
          {:error, reason}
      end
    end
  end

  defp check_image_rate(user_id) do
    if recent_image_count(user_id, @image_rate_window_s) >= @image_rate_limit,
      do: {:error, :rate_limited},
      else: :ok
  end

  # Checked before uploading so a full chat doesn't leave orphan files.
  defp check_image_limit(order_id) do
    if count_images(order_id) >= @image_limit, do: {:error, :image_limit_reached}, else: :ok
  end

  # Milliseconds, so several photos sent in the same second don't overwrite each other.
  defp upload_chat_image(order, upload) do
    UploadImage.upload(upload, @image_folder,
      filename: "#{order.order_number}_#{System.os_time(:millisecond)}",
      allowed_types: @image_types,
      max_bytes: @image_max_bytes
    )
  end

  # Locks the order row so two senders can't both slip in image #100.
  # Returns {:ok, {message, image_count_after_insert}}.
  defp insert_image_message(order_id, attrs) do
    Repo.transaction(fn ->
      Repo.one!(from o in Order, where: o.id == ^order_id, lock: "FOR UPDATE", select: o.id)
      count = count_images(order_id)

      if count >= @image_limit, do: Repo.rollback(:image_limit_reached)

      case %Message{} |> Message.changeset(attrs) |> Repo.insert() do
        {:ok, message} -> {message, count + 1}
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp broadcast_new(message) do
    message = Repo.preload(message, [:recipient, sender: :profile])

    Phoenix.PubSub.broadcast(
      @pubsub,
      "order_messages:#{message.order_id}",
      {:new_message, message}
    )

    Phoenix.PubSub.broadcast(@pubsub, @providers_topic, {:new_message, message})
    message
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
      last_body: preview_body(message),
      last_sender_role: message.sender_role,
      last_at: message.inserted_at
    }
  end

  @doc "Inbox preview text: the body, or \"📷 Photo\" for an image-only message."
  def preview_body(%{body: body, image_url: url}) when body in [nil, ""] and is_binary(url),
    do: "📷 Photo"

  def preview_body(message), do: message.body

  defp load_orders([]), do: %{}

  defp load_orders(ids) do
    from(o in Udo.Orders.Order, where: o.id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end
end
