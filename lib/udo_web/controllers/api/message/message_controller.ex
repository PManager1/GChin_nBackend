defmodule UdoWeb.Api.MessageController do
  use UdoWeb, :controller

  alias Udo.Messages
  alias UdoWeb.Api.UploadErrors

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
  # meta.customer_name / driver_name / order_number build the chat header.
  def index(conn, %{"order_id" => order_id}) do
    if Messages.can_access_order?(conn.assigns.current_user, order_id) do
      order = Udo.Repo.get!(Udo.Orders.Order, order_id)

      render(conn, :index,
        messages: Messages.list_messages(order_id),
        meta: Map.merge(image_meta(Messages.count_images(order_id)), Messages.chat_names(order))
      )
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

  defp forbidden(conn) do
    conn
    |> put_status(:forbidden)
    |> json(%{success: false, message: "Not allowed."})
  end
end
