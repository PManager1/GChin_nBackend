defmodule UdoWeb.Api.MessageController do
  use UdoWeb, :controller

  alias Udo.Messages

  # GET /api/v1/chat/threads  (providers only)
  def threads(conn, _params) do
    if Messages.provider?(conn.assigns.current_user) do
      render(conn, :threads, threads: Messages.list_threads())
    else
      forbidden(conn)
    end
  end

  # GET /api/v1/orders/:order_id/messages
  def index(conn, %{"order_id" => order_id}) do
    if Messages.can_access_order?(conn.assigns.current_user, order_id) do
      render(conn, :index, messages: Messages.list_messages(order_id))
    else
      forbidden(conn)
    end
  end

  # POST /api/v1/orders/:order_id/messages
  def create(conn, %{"order_id" => order_id, "body" => body} = params) do
    user = conn.assigns.current_user

    if Messages.can_access_order?(user, order_id) do
      message_params = %{
        "order_id" => order_id,
        "sender_id" => user.id,
        "recipient_id" => params["recipient_id"],
        # Derived on the server; a client-sent sender_role is ignored.
        "sender_role" => Messages.role_for(user, order_id),
        "body" => body,
        "image_url" => params["image_url"]
      }

      case Messages.create_message(message_params) do
        {:ok, message} ->
          conn
          |> put_status(:created)
          |> render(:show, message: message)

        {:error, changeset} ->
          errors = Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)

          conn
          |> put_status(:unprocessable_entity)
          |> json(%{success: false, errors: errors})
      end
    else
      forbidden(conn)
    end
  end

  defp forbidden(conn) do
    conn
    |> put_status(:forbidden)
    |> json(%{success: false, message: "Not allowed."})
  end
end
