defmodule UdoWeb.Api.MessageController do
  use UdoWeb, :controller

  alias Udo.Messages
  alias UdoWeb.Api.UploadErrors

  require Logger

  # GET /api/v1/chat/threads  (providers only)
  def threads(conn, _params) do
    user = conn.assigns.current_user

    if Messages.provider?(user) do
      render(conn, :threads, threads: Messages.list_threads(user))
    else
      forbidden(conn)
    end
  end

  # GET /api/v1/orders/:order_id/messages
  # meta.image_count lets clients show "X of 100 images left" and disable the photo button;
  # meta.customer_name / driver_name / order_number build the chat header;
  # meta.chat_state ("open" / "read_only" / "hidden") and meta.voice (enabled, min_ms, max_ms)
  # tell the apps whether to show the input and the mic.
  def index(conn, %{"order_id" => order_id}) do
    if Messages.can_access_order?(conn.assigns.current_user, order_id) do
      order = Udo.Repo.get!(Udo.Orders.Order, order_id)

      meta =
        image_meta(Messages.count_images(order_id))
        |> Map.merge(Messages.chat_names(order))
        |> Map.merge(%{chat_state: Messages.chat_state(order), voice: Messages.voice_meta()})

      render(conn, :index, messages: Messages.list_messages(order_id), meta: meta)
    else
      forbidden(conn)
    end
  end

  # POST /api/v1/orders/:order_id/messages
  def create(conn, %{"order_id" => order_id} = params) do
    user = conn.assigns.current_user

    if Messages.can_access_order?(user, order_id) do
      message_params = %{
        "order_id" => order_id,
        "sender_id" => user.id,
        "recipient_id" => params["recipient_id"],
        # Derived on the server; a client-sent sender_role is ignored.
        "sender_role" => Messages.role_for(user, order_id),
        "body" => trim(params["body"]),
        "image_url" => params["image_url"],
        "line_id" => params["line_id"]
      }

      case Messages.create_message(message_params) do
        {:ok, message} ->
          conn
          |> put_status(:created)
          |> render(:show, message: message)

        {:error, :chat_closed} ->
          chat_closed(conn)

        {:error, %Ecto.Changeset{} = changeset} ->
          changeset_error(conn, changeset)

        {:error, _} ->
          forbidden(conn)
      end
    else
      forbidden(conn)
    end
  end

  # POST /api/v1/orders/:order_id/messages/read
  # Marks the other side's messages read; they get a "read" event ("Seen").
  def read(conn, %{"order_id" => order_id}) do
    user = conn.assigns.current_user

    if Messages.can_access_order?(user, order_id) do
      json(conn, %{success: true, marked: Messages.mark_read(order_id, user)})
    else
      forbidden(conn)
    end
  end

  # POST /api/v1/orders/:order_id/messages/image
  # multipart: image (required), body (caption), sender_lat / sender_lng / sender_accuracy_m (optional)
  # Saved to R2 as messages/<order_number>_<unix_ms>.<ext>; both sides get it over chat:* as "new_message".
  def create_image(conn, %{"order_id" => order_id} = params) do
    user = conn.assigns.current_user

    with true <- Messages.can_access_order?(user, order_id),
         %Udo.Orders.Order{} = order <- Udo.Repo.get(Udo.Orders.Order, order_id) do
      attrs = Map.put(params, "body", trim(params["body"]))

      case Messages.create_image_message(user, order, params["image"], attrs) do
        {:ok, message, image_count} ->
          conn
          |> put_status(:created)
          |> render(:show, message: message, meta: image_meta(image_count))

        {:error, :image_limit_reached} ->
          UploadErrors.error_json(
            conn,
            :unprocessable_entity,
            "image_limit_reached",
            "You have reached the maximum limit of #{Messages.image_limit()} images for this chat session."
          )

        {:error, :rate_limited} ->
          UploadErrors.error_json(
            conn,
            :too_many_requests,
            "rate_limited",
            "You're sending images too fast. Please wait a moment."
          )

        {:error, %Ecto.Changeset{} = changeset} ->
          changeset_error(conn, changeset)

        {:error, :chat_closed} ->
          chat_closed(conn)

        {:error, reason} ->
          UploadErrors.render(conn, reason)
      end
    else
      _ -> forbidden(conn)
    end
  end

  # POST /api/v1/orders/:order_id/messages/voice
  # multipart: audio (.m4a, AAC, required), duration_ms (what the app recorded)
  # The server checks the real file (type, size, length from its header) and the limits, stores it
  # in the private voice bucket, and both sides get it over chat:* as "new_message".
  def create_voice(conn, %{"order_id" => order_id} = params) do
    user = conn.assigns.current_user

    with true <- Messages.can_access_order?(user, order_id),
         %Udo.Orders.Order{} = order <- Udo.Repo.get(Udo.Orders.Order, order_id) do
      case Messages.create_voice_message(user, order, params["audio"], params) do
        {:ok, message} ->
          conn
          |> put_status(:created)
          |> render(:show, message: message)

        {:error, reason} ->
          voice_error(conn, reason)
      end
    else
      _ -> forbidden(conn)
    end
  end

  # GET /api/v1/messages/:id/audio
  # The voice file, for the order's customer or shopper only. 410 once it can't be played anymore.
  def audio(conn, %{"id" => id}) do
    send_voice(conn, conn.assigns.current_user, id)
  end

  # GET /chat/audio/:id (web chat <audio> player, logged in with the browser session)
  def web_audio(conn, %{"id" => id}) do
    user =
      case get_session(conn, "user_token") do
        nil -> nil
        token -> Udo.Auth.get_user_by_session_token(token)
      end

    if user, do: send_voice(conn, user, id), else: send_resp(conn, :unauthorized, "")
  end

  # POST /api/v1/messages/:id/played  (recipient started playing; the sender sees "Played")
  def played(conn, %{"id" => id}) do
    case Messages.mark_played(conn.assigns.current_user, id) do
      {:ok, message} -> json(conn, %{success: true, played_at: message.played_at})
      {:error, _} -> not_found(conn)
    end
  end

  # POST /api/v1/messages/:id/report  (flags the other side's message for review)
  def report(conn, %{"id" => id}) do
    case Messages.report_message(conn.assigns.current_user, id) do
      :ok -> json(conn, %{success: true})
      {:error, _} -> not_found(conn)
    end
  end

  defp send_voice(conn, user, id) do
    case Messages.fetch_voice(user, id) do
      {:ok, bytes} ->
        conn
        |> put_resp_content_type("audio/mp4", nil)
        |> put_resp_header("cache-control", "private, max-age=300")
        |> send_audio(bytes)

      {:error, :expired} ->
        UploadErrors.error_json(conn, :gone, "voice_expired", "This voice message has expired.")

      {:error, :not_found} ->
        not_found(conn)

      {:error, reason} ->
        Logger.error("[voice] couldn't read audio #{id}: #{inspect(reason)}")
        UploadErrors.error_json(conn, :bad_gateway, "voice_unavailable", "Couldn't load this voice message.")
    end
  end

  @doc """
  Sends audio with HTTP range support: Safari's player (and streaming players) ask for
  "Range: bytes=a-b" and won't play a file served only whole. One range per request.
  """
  def send_audio(conn, bytes) do
    size = byte_size(bytes)
    conn = put_resp_header(conn, "accept-ranges", "bytes")

    case get_req_header(conn, "range") do
      [range | _] ->
        case parse_range(range, size) do
          {:ok, first, last} ->
            conn
            |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
            |> send_resp(206, binary_part(bytes, first, last - first + 1))

          :error ->
            conn
            |> put_resp_header("content-range", "bytes */#{size}")
            |> send_resp(416, "")
        end

      [] ->
        send_resp(conn, 200, bytes)
    end
  end

  # "bytes=0-1" / "bytes=100-" / "bytes=-500" (last 500) → {:ok, first, last}, clamped to the file.
  defp parse_range("bytes=" <> spec, size) when size > 0 do
    case String.split(String.trim(spec), "-", parts: 2) do
      ["", suffix] ->
        with {n, ""} when n > 0 <- Integer.parse(suffix), do: {:ok, max(size - n, 0), size - 1}, else: (_ -> :error)

      [first, ""] ->
        with {f, ""} when f < size <- Integer.parse(first), do: {:ok, f, size - 1}, else: (_ -> :error)

      [first, last] ->
        with {f, ""} <- Integer.parse(first),
             {l, ""} when l >= f and f < size <- Integer.parse(last) do
          {:ok, f, min(l, size - 1)}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp parse_range(_range, _size), do: :error

  defp voice_error(conn, :voice_limit_reached),
    do:
      UploadErrors.error_json(
        conn,
        :unprocessable_entity,
        "voice_limit_reached",
        "Voice message limit reached for this order. You can still send text."
      )

  defp voice_error(conn, :rate_limited),
    do:
      UploadErrors.error_json(
        conn,
        :too_many_requests,
        "rate_limited",
        "You're sending voice messages too fast. Please wait a moment."
      )

  defp voice_error(conn, :chat_closed), do: chat_closed(conn)

  defp voice_error(conn, :voice_disabled),
    do: UploadErrors.error_json(conn, :unprocessable_entity, "voice_disabled", "Voice messages are turned off right now.")

  defp voice_error(conn, :too_short),
    do: UploadErrors.error_json(conn, :unprocessable_entity, "too_short", "Voice message is too short.")

  defp voice_error(conn, :too_long),
    do: UploadErrors.error_json(conn, :unprocessable_entity, "too_long", "Voice messages can be up to 60 seconds.")

  defp voice_error(conn, :too_large),
    do: UploadErrors.error_json(conn, :unprocessable_entity, "too_large", "This voice message is too large.")

  defp voice_error(conn, reason) when reason in [:invalid_audio, :not_allowed],
    do: UploadErrors.error_json(conn, :unprocessable_entity, "invalid_audio", "This voice message couldn't be sent.")

  defp voice_error(conn, %Ecto.Changeset{} = changeset), do: changeset_error(conn, changeset)
  defp voice_error(conn, reason), do: UploadErrors.render(conn, reason)

  defp image_meta(count) do
    limit = Messages.image_limit()
    %{image_count: count, image_limit: limit, images_remaining: max(limit - count, 0)}
  end

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(_), do: nil

  defp changeset_error(conn, changeset) do
    errors = Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{success: false, errors: errors})
  end

  defp chat_closed(conn) do
    UploadErrors.error_json(conn, :unprocessable_entity, "chat_closed", "This chat is closed.")
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> json(%{success: false, message: "Not found."})
  end

  defp forbidden(conn) do
    conn
    |> put_status(:forbidden)
    |> json(%{success: false, message: "Not allowed."})
  end
end
