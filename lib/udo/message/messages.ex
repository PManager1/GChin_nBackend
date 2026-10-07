defmodule Udo.Messages do
  @moduledoc """
  The Messages context for real-time customer and driver chat.

  Who may read and write an order's chat (`chat_role/2`): its customer, its
  claimed shopper, and, only while nobody has claimed it, any provider. A
  claim revokes the other providers (`revoke/1`). Events for an unclaimed
  order go to every provider's inbox; once claimed, only to the shopper's.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Messages.Message
  alias Udo.Orders.{Order, Status}
  alias Udo.Upload.UploadImage

  @pubsub Udo.PubSub

  # Chat images: R2 folder, per-chat cap, per-sender rate limit, accepted files.
  @image_folder "messages"
  @image_limit 100
  @image_rate_limit 10
  @image_rate_window_s 60
  @image_max_bytes 8_000_000
  @image_types ["image/jpeg", "image/png", "image/heic", "image/heif", "image/webp"]

  # Unclaimed orders: every provider's inbox. Claimed: "provider_messages:<shopper_id>".
  @providers_topic "provider_messages"

  # After delivery or cancel the chat is read-only, then hidden after this long.
  @read_only_for_s 24 * 3600

  def subscribe(order_id) do
    Phoenix.PubSub.subscribe(@pubsub, "order_messages:#{order_id}")
  end

  @doc "A provider's inbox: unclaimed orders (shared) plus orders they claimed (their own topic)."
  def subscribe_providers(%{id: user_id}) do
    Phoenix.PubSub.subscribe(@pubsub, @providers_topic)
    Phoenix.PubSub.subscribe(@pubsub, providers_topic(user_id))
  end

  defp providers_topic(user_id), do: "#{@providers_topic}:#{user_id}"

  defp providers_topic_for(%Order{shopper_id: nil}), do: @providers_topic
  defp providers_topic_for(%Order{shopper_id: shopper_id}), do: providers_topic(shopper_id)

  # The order's own topic (customer + anyone in its chat) and the provider inbox(es) allowed to see it.
  defp broadcast_order(%Order{} = order, event) do
    Phoenix.PubSub.broadcast(@pubsub, "order_messages:#{order.id}", event)
    Phoenix.PubSub.broadcast(@pubsub, providers_topic_for(order), event)
  end

  def list_messages(order_id) do
    Message
    |> where([m], m.order_id == ^order_id)
    |> order_by([m], asc: m.inserted_at)
    |> Repo.all()
    |> Repo.preload([:recipient, :order, sender: :profile])
  end

  @doc """
  Saves and broadcasts a message. `{:error, :chat_closed}` once the order is
  delivered or cancelled, `{:error, :not_found}` for an unknown order.
  """
  def create_message(attrs) do
    with {:ok, order} <- open_order(attrs["order_id"]) do
      %Message{}
      |> Message.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, message} -> {:ok, broadcast_new(message, order)}
        error -> error
      end
    end
  end

  defp open_order(order_id) do
    case get_order(order_id) do
      nil -> {:error, :not_found}
      order -> if chat_state(order) == "open", do: {:ok, order}, else: {:error, :chat_closed}
    end
  end

  @doc """
  A line the server writes into the chat ("Jay suggested a replacement for
  Butter"), tied to an order line so the apps can jump to it. Sent as the
  shopper with `kind: "system"`, and never pushed.
  """
  def post_system(%Order{shopper_id: shopper_id} = order, line_id, body) when not is_nil(shopper_id) do
    create_message(%{
      "order_id" => order.id,
      "sender_id" => shopper_id,
      "sender_role" => "system",
      "kind" => "system",
      "line_id" => line_id,
      "body" => body
    })
  end

  def post_system(_order, _line_id, _body), do: {:error, :no_shopper}

  @doc """
  `"open"`, then `"read_only"` once the order is completed or cancelled, then
  `"hidden"` #{div(@read_only_for_s, 3600)}h after that.
  """
  def chat_state(%Order{} = order, now \\ DateTime.utc_now()) do
    if Status.terminal?(order.status) do
      ended = order.delivered_at || order.cancelled_at || order.updated_at

      if ended && DateTime.diff(now, to_utc(ended)) > @read_only_for_s,
        do: "hidden",
        else: "read_only"
    else
      "open"
    end
  end

  defp to_utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
  defp to_utc(at), do: at

  @doc "The other side's messages this user hasn't read yet."
  def unread_count(order_id, %{id: user_id}) do
    Message
    |> where([m], m.order_id == ^order_id and m.sender_id != ^user_id and is_nil(m.read_at))
    |> Repo.aggregate(:count)
  end

  @doc """
  Marks the other side's messages read and tells the order's chat, so the
  sender sees "Seen". Returns how many were marked.
  """
  def mark_read(order_id, %{id: user_id}) do
    with %Order{} = order <- get_order(order_id) do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {count, _} =
        Message
        |> where([m], m.order_id == ^order.id and m.sender_id != ^user_id and is_nil(m.read_at))
        |> Repo.update_all(set: [read_at: now])

      if count > 0, do: broadcast_order(order, {:read, %{order_id: order.id, reader_id: user_id, at: now}})
      count
    else
      _ -> 0
    end
  end

  @doc """
  Called when someone claims the order: every chat process re-checks access,
  and providers who aren't the shopper are dropped.
  """
  def revoke(order_id) do
    event = {:chat_revoke, order_id}
    Phoenix.PubSub.broadcast(@pubsub, "order_messages:#{order_id}", event)
    Phoenix.PubSub.broadcast(@pubsub, @providers_topic, event)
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

  @doc """
  First word of the profile's first name ("Jay 650" → "Jay"), or nil. Never a
  last name, phone or email: the apps fall back to "Your shopper" / "Customer".
  """
  def display_name(%Udo.Accounts.Profile{first_name: first}) when is_binary(first) do
    case String.split(first) do
      [name | _] -> name
      [] -> nil
    end
  end

  def display_name(_), do: nil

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
    with {:ok, _open} <- open_order(order.id),
         :ok <- check_image_rate(user.id),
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
          {:ok, broadcast_new(message, order), count}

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

  defp broadcast_new(message, order) do
    message = %{Repo.preload(message, [:recipient, sender: :profile]) | order: order}
    broadcast_order(order, {:new_message, message})
    notify(message, order)
    message
  end

  # Push to whoever should hear about it (see push_target/2), in the background.
  defp notify(message, order) do
    with {user_id, app} <- push_target(message, order) do
      title = sender_name(message) || if(app == "udo", do: "Your shopper", else: "Customer")

      Udo.Push.notify_user(user_id, app, title, preview_body(message), %{
        "type" => "chat",
        "order_id" => order.id
      })
    end
  end

  @doc """
  Who gets a push for a new message, as `{user_id, app}`, or nil:

    * system lines: nobody (the order-status push covers them)
    * the customer, before anyone claims the order: nobody (it waits in the shared inbox)
    * the customer, after a claim: the shopper (U-DO Pro)
    * a provider: the customer (U-DO)
  """
  def push_target(%Message{kind: "system"}, _order), do: nil
  def push_target(%Message{sender_id: id}, %Order{user_id: id, shopper_id: nil}), do: nil
  def push_target(%Message{sender_id: id}, %Order{user_id: id, shopper_id: shopper_id}), do: {shopper_id, "pro"}
  def push_target(%Message{}, %Order{user_id: customer_id}), do: {customer_id, "udo"}

  @doc "Ephemeral \"is typing\" signal. Nothing is stored."
  def broadcast_typing(order_id, user_id, role) do
    with %Order{} = order <- get_order(order_id) do
      broadcast_order(order, {:typing, %{order_id: order.id, user_id: user_id, role: role}})
    end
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
  This user's side in the order's chat, or nil when they may not see it:
  `"customer"` for the order's customer, `"driver"` for its claimed shopper
  and, while nobody has claimed it, for any provider.
  """
  def chat_role(%{id: user_id} = user, %Order{} = order) do
    cond do
      order.user_id == user_id -> "customer"
      order.shopper_id == user_id -> "driver"
      is_nil(order.shopper_id) and provider?(user) -> "driver"
      true -> nil
    end
  end

  def chat_role(_user, _order), do: nil

  def can_access_order?(user, order_id), do: chat_role(user, get_order(order_id)) != nil

  def get_order(%Order{id: id}), do: get_order(id)

  def get_order(order_id) do
    case Ecto.UUID.cast(order_id) do
      {:ok, uuid} -> Repo.get(Order, uuid)
      :error -> nil
    end
  end

  @doc """
  Provider inbox: one entry per order this provider may see (unclaimed, or
  claimed by them), newest activity first, with `unread_count`.
  Shared by the web /chat page and GET /api/v1/chat/threads.
  """
  def list_threads(%{id: user_id}, limit \\ 200) do
    latest =
      from(m in Message,
        join: o in Order,
        on: o.id == m.order_id,
        where: is_nil(o.shopper_id) or o.shopper_id == ^user_id or o.user_id == ^user_id,
        order_by: [desc: m.inserted_at],
        limit: ^limit
      )
      |> Repo.all()
      |> Enum.uniq_by(& &1.order_id)

    ids = Enum.map(latest, & &1.order_id)
    orders = load_orders(ids)
    unread = unread_counts(ids, user_id)

    Enum.map(latest, fn message ->
      message
      |> thread_from(orders[message.order_id])
      |> Map.put(:unread_count, Map.get(unread, message.order_id, 0))
    end)
  end

  defp unread_counts([], _user_id), do: %{}

  defp unread_counts(order_ids, user_id) do
    from(m in Message,
      where: m.order_id in ^order_ids and m.sender_id != ^user_id and is_nil(m.read_at),
      group_by: m.order_id,
      select: {m.order_id, count(m.id)}
    )
    |> Repo.all()
    |> Map.new()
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
