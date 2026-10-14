defmodule Udo.Messages do
  @moduledoc """
  The Messages context for real-time customer and driver chat.

  Who may read and write an order's chat (`chat_role/2`): its customer, its
  claimed shopper, and, only while nobody has claimed it, any provider. A
  claim revokes the other providers (`revoke/1`). Events for an unclaimed
  order go to every provider's inbox; once claimed, only to the shopper's.
  """

  import Ecto.Query, warn: false
  require Logger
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

  # Voice messages: limits and retention live in `config :udo, :voice_messages` (config.exs).
  @voice_types ["audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac"]
  # The app's duration may differ from the file's by this much; the 60 s auto-stop may run a little over.
  @voice_slack_ms 1_500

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
    * the customer, after a claim: the shopper (Pro app)
    * a provider: the customer (customer app)
  """
  def push_target(%Message{kind: "system"}, _order), do: nil
  def push_target(%Message{sender_id: id}, %Order{user_id: id, shopper_id: nil}), do: nil
  def push_target(%Message{sender_id: id}, %Order{user_id: id, shopper_id: shopper_id}), do: {shopper_id, "pro"}
  def push_target(%Message{}, %Order{user_id: customer_id}), do: {customer_id, "udo"}

  ## Voice messages
  #
  # The app posts the .m4a (multipart) and the server checks the real file: type, size and
  # the length read from its header. It goes to the private R2 voice bucket as
  # "voice/<order_id>/<uuid>.m4a" and is only served back through `fetch_voice/2`.

  def voice_setting(key), do: Application.get_env(:udo, :voice_messages, [])[key]

  def voice_enabled?, do: voice_setting(:enabled) == true

  @doc "What the apps need to show or hide the mic and the record timer."
  def voice_meta do
    %{enabled: voice_enabled?(), min_ms: voice_setting(:min_ms), max_ms: voice_setting(:max_ms)}
  end

  @doc """
  Checks and stores a voice message, then broadcasts and pushes it like any other message.
  `attrs` may hold "duration_ms" (what the app recorded) and "recipient_id".

  Returns {:ok, message} or {:error, reason}, where reason is :voice_disabled, :chat_closed,
  :not_allowed, :invalid_audio, :too_large, :too_short, :too_long, :rate_limited,
  :voice_limit_reached, an upload error, or a changeset. Every rejection is logged.
  """
  def create_voice_message(user, %Order{} = order, upload, attrs \\ %{}) do
    with :ok <- check_voice_enabled(),
         {:ok, _open} <- open_order(order.id),
         :ok <- check_voice_sender(user, order),
         {:ok, bytes} <- read_voice(upload),
         {:ok, duration_ms} <- check_voice_duration(bytes, attrs["duration_ms"]),
         :ok <- check_voice_rate(user.id),
         :ok <- check_voice_limits(order.id, user.id, duration_ms),
         key = "voice/#{order.id}/#{Ecto.UUID.generate()}.m4a",
         :ok <- Udo.Upload.UploadImage.put_private(voice_setting(:bucket), key, bytes, "audio/mp4") do
      message_attrs = %{
        "order_id" => order.id,
        "sender_id" => user.id,
        "sender_role" => role_for(user, order.id),
        "recipient_id" => attrs["recipient_id"],
        "kind" => "voice",
        "audio_key" => key,
        "duration_ms" => duration_ms,
        "size_bytes" => byte_size(bytes)
      }

      case insert_voice_message(order.id, user.id, duration_ms, message_attrs) do
        {:ok, message} ->
          Logger.info("[voice] sent order=#{order.id} user=#{user.id} ms=#{duration_ms} bytes=#{byte_size(bytes)}")
          {:ok, broadcast_new(message, order)}

        {:error, reason} ->
          # Closed or over a limit while uploading: don't leave the file behind.
          Udo.Upload.UploadImage.delete_private(voice_setting(:bucket), key)
          {:error, reason}
      end
    end
    |> log_voice_rejection(order, user)
  end

  defp log_voice_rejection({:error, reason} = error, order, user) do
    reason = if is_struct(reason, Ecto.Changeset), do: :invalid, else: reason
    Logger.warning("[voice] rejected order=#{order.id} user=#{user.id} reason=#{inspect(reason)}")
    error
  end

  defp log_voice_rejection(ok, _order, _user), do: ok

  defp check_voice_enabled, do: if(voice_enabled?(), do: :ok, else: {:error, :voice_disabled})

  defp check_voice_sender(user, order),
    do: if(chat_role(user, order), do: :ok, else: {:error, :not_allowed})

  # The file must be an MP4/M4A container ("ftyp" box first) of an allowed type and size.
  defp read_voice(%Plug.Upload{content_type: type, path: path}) do
    max = voice_setting(:max_bytes)

    with true <- type in @voice_types || {:error, :invalid_audio},
         {:ok, %{size: size}} <- File.stat(path),
         true <- size <= max || {:error, :too_large},
         {:ok, <<_::32, "ftyp", _::binary>> = bytes} <- File.read(path) do
      {:ok, bytes}
    else
      {:ok, _not_mp4} -> {:error, :invalid_audio}
      {:error, _} = error -> error
    end
  end

  defp read_voice(_), do: {:error, :invalid_audio}

  # The length comes from the file itself; the app's number must agree with it.
  defp check_voice_duration(bytes, claimed) do
    with {:ok, file_ms} <- mp4_duration_ms(bytes),
         :ok <- check_claimed_duration(file_ms, claimed) do
      cond do
        file_ms < voice_setting(:min_ms) -> {:error, :too_short}
        file_ms > voice_setting(:max_ms) + @voice_slack_ms -> {:error, :too_long}
        true -> {:ok, min(file_ms, voice_setting(:max_ms))}
      end
    end
  end

  defp check_claimed_duration(_file_ms, nil), do: :ok

  defp check_claimed_duration(file_ms, claimed) do
    case Integer.parse(to_string(claimed)) do
      {ms, _} when abs(ms - file_ms) <= @voice_slack_ms -> :ok
      _ -> {:error, :invalid_audio}
    end
  end

  @doc """
  Length of an MP4/M4A file in ms, read from moov/mvhd. Walks every top-level box,
  because Android's recorder writes moov at the end of the file.
  """
  def mp4_duration_ms(bytes) do
    with {:ok, moov} <- find_box(bytes, "moov"),
         {:ok, mvhd} <- find_box(moov, "mvhd") do
      case mvhd do
        <<0, _flags::24, _created::32, _modified::32, scale::32, duration::32, _::binary>> when scale > 0 ->
          {:ok, div(duration * 1000, scale)}

        <<1, _flags::24, _created::64, _modified::64, scale::32, duration::64, _::binary>> when scale > 0 ->
          {:ok, div(duration * 1000, scale)}

        _ ->
          {:error, :invalid_audio}
      end
    end
  end

  # Returns the payload of the first box of `type` among the boxes in `bytes`.
  defp find_box(<<1::32, type::binary-4, size::64, rest::binary>>, want) when size >= 16 do
    box_payload(rest, type, size - 16, want)
  end

  defp find_box(<<0::32, type::binary-4, rest::binary>>, want) do
    if type == want, do: {:ok, rest}, else: {:error, :invalid_audio}
  end

  defp find_box(<<size::32, type::binary-4, rest::binary>>, want) when size >= 8 do
    box_payload(rest, type, size - 8, want)
  end

  defp find_box(_bytes, _want), do: {:error, :invalid_audio}

  defp box_payload(rest, type, len, want) when byte_size(rest) >= len do
    <<payload::binary-size(^len), next::binary>> = rest
    if type == want, do: {:ok, payload}, else: find_box(next, want)
  end

  defp box_payload(_rest, _type, _len, _want), do: {:error, :invalid_audio}

  # Per user: one every `min_gap_s`, at most `per_minute` a minute.
  defp check_voice_rate(user_id) do
    now = DateTime.utc_now()
    gap_since = DateTime.add(now, -voice_setting(:min_gap_s), :second)
    minute_since = DateTime.add(now, -60, :second)

    {last_gap, last_minute} =
      from(m in Message,
        where: m.sender_id == ^user_id and m.kind == "voice" and m.inserted_at >= ^minute_since,
        select: {count(fragment("CASE WHEN ? >= ? THEN 1 END", m.inserted_at, ^gap_since)), count(m.id)}
      )
      |> Repo.one()

    if last_gap > 0 or last_minute >= voice_setting(:per_minute),
      do: {:error, :rate_limited},
      else: :ok
  end

  # Per user, per order: at most `per_order_count` messages and `per_order_total_ms` of audio.
  defp check_voice_limits(order_id, user_id, duration_ms) do
    {count, total_ms} =
      from(m in Message,
        where: m.order_id == ^order_id and m.sender_id == ^user_id and m.kind == "voice",
        select: {count(m.id), coalesce(sum(m.duration_ms), 0)}
      )
      |> Repo.one()

    if count >= voice_setting(:per_order_count) or total_ms + duration_ms > voice_setting(:per_order_total_ms),
      do: {:error, :voice_limit_reached},
      else: :ok
  end

  # Locks the order row, then re-checks it's still open and under the limits, so an upload
  # that was in flight when the order closed (or two at once) can't slip in.
  defp insert_voice_message(order_id, user_id, duration_ms, attrs) do
    Repo.transaction(fn ->
      order = Repo.one!(from o in Order, where: o.id == ^order_id, lock: "FOR UPDATE")

      with :ok <- if(chat_state(order) == "open", do: :ok, else: {:error, :chat_closed}),
           :ok <- check_voice_limits(order_id, user_id, duration_ms),
           {:ok, message} <- %Message{} |> Message.changeset(attrs) |> Repo.insert() do
        message
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  A voice message's audio for someone in its chat: {:ok, bytes}, or {:error, reason} with
  :not_found (no such message, or not theirs to hear) or :expired (more than `playable_days`
  after the order ended, or the file was removed). An expired file may still be kept in R2.
  """
  def fetch_voice(user, message_id) do
    with %Message{kind: "voice"} = message <- get_message(message_id),
         %Order{} = order <- get_order(message.order_id),
         true <- chat_role(user, order) != nil,
         false <- voice_expired?(%{message | order: order}) do
      case Udo.Upload.UploadImage.get_private(voice_setting(:bucket), message.audio_key) do
        {:error, :not_found} -> {:error, :expired}
        result -> result
      end
    else
      true -> {:error, :expired}
      _ -> {:error, :not_found}
    end
  end

  @doc "True when the apps can no longer play it (needs `order` loaded)."
  def voice_expired?(message, now \\ DateTime.utc_now())
  def voice_expired?(%Message{deleted_at: %DateTime{}}, _now), do: true

  def voice_expired?(%Message{order: %Order{} = order}, now) do
    case ended_at(order) do
      nil -> false
      ended -> DateTime.diff(now, ended) > voice_setting(:playable_days) * 86_400
    end
  end

  def voice_expired?(_message, _now), do: false

  defp ended_at(%Order{} = order) do
    if Status.terminal?(order.status) do
      at = order.delivered_at || order.cancelled_at || order.updated_at
      at && to_utc(at)
    end
  end

  @doc """
  The recipient played a voice message: sets played_at once and tells the chat, so the
  sender sees "Played". The sender playing their own message changes nothing.
  """
  def mark_played(user, message_id) do
    with %Message{kind: "voice"} = message <- get_message(message_id),
         %Order{} = order <- get_order(message.order_id),
         true <- chat_role(user, order) != nil do
      if message.sender_id == user.id or message.played_at do
        {:ok, message}
      else
        now = DateTime.utc_now() |> DateTime.truncate(:second)
        {:ok, message} = message |> Ecto.Changeset.change(played_at: now) |> Repo.update()
        broadcast_order(order, {:played, %{order_id: order.id, message_id: message.id, at: now}})
        {:ok, message}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "Flags the other side's message for review. Reported voice files are never auto-deleted."
  def report_message(user, message_id) do
    with %Message{} = message <- get_message(message_id),
         %Order{} = order <- get_order(message.order_id),
         true <- chat_role(user, order) != nil,
         true <- message.sender_id != user.id do
      if is_nil(message.reported_at) do
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        message
        |> Ecto.Changeset.change(reported_at: now, reported_by_id: user.id)
        |> Repo.update!()

        Logger.warning("[chat] message reported message=#{message.id} order=#{order.id} by=#{user.id}")
      end

      :ok
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Removes voice files from R2 once their order ended more than `retention_days` ago and
  sets deleted_at (the row stays). Skips orders with evidence_hold and any order where a
  message was reported. Run by `Udo.Picking.Sweeper`. Returns how many were removed.
  """
  def delete_expired_voice(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -voice_setting(:retention_days) * 86_400, :second)
    naive_cutoff = DateTime.to_naive(cutoff)
    reported = from(r in Message, where: not is_nil(r.reported_at), select: r.order_id)

    from(m in Message,
      join: o in Order,
      on: o.id == m.order_id,
      where: m.kind == "voice" and is_nil(m.deleted_at) and not is_nil(m.audio_key),
      where: o.status in ["completed", "cancelled"] and o.evidence_hold == false,
      where: m.inserted_at < ^cutoff,
      where: fragment("COALESCE(?, ?, ?)", o.delivered_at, o.cancelled_at, o.updated_at) < ^naive_cutoff,
      where: o.id not in subquery(reported),
      limit: 200
    )
    |> Repo.all()
    |> Enum.count(fn message ->
      case Udo.Upload.UploadImage.delete_private(voice_setting(:bucket), message.audio_key) do
        :ok ->
          message
          |> Ecto.Changeset.change(deleted_at: DateTime.truncate(now, :second))
          |> Repo.update!()

          true

        {:error, reason} ->
          Logger.warning("[voice] couldn't delete #{message.id}: #{inspect(reason)}")
          false
      end
    end)
  end

  @doc "The order is completed or cancelled: open chats hide the input right away."
  def broadcast_closed(%Order{} = order) do
    broadcast_order(order, {:chat_closed, %{order_id: order.id, state: chat_state(order)}})
  end

  defp get_message(message_id) do
    case Ecto.UUID.cast(message_id) do
      {:ok, uuid} -> Repo.get(Message, uuid)
      :error -> nil
    end
  end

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

  @doc "Inbox and push preview: the body, \"📷 Photo\" for an image-only message, \"🎤 Voice message\"."
  def preview_body(%{kind: "voice"}), do: "🎤 Voice message"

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
