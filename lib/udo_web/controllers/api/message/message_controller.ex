defmodule UdoWeb.Api.V1.MessageController do
  use UdoWeb, :controller

  alias Udo.Messages

  action_fallback UdoWeb.FallbackController

  # GET /api/v1/orders/:order_id/messages
  def index(conn, %{"order_id" => order_id}) do
    messages = Messages.list_messages(order_id)
    render(conn, :index, messages: messages)
  end

  # POST /api/v1/orders/:order_id/messages
  def create(conn, %{"order_id" => order_id, "body" => body} = params) do
    user = conn.assigns.current_user

    role = params["sender_role"] || "customer"

    message_params = %{
      "order_id" => order_id,
      "sender_id" => user.id,
      "recipient_id" => params["recipient_id"],
      "sender_role" => role,
      "body" => body,
      "image_url" => params["image_url"]
    }

    case Messages.create_message(message_params) do
      {:ok, message} ->
        conn
        |> put_status(:created)
        |> render(:show, message: message)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(UdoWeb.ChangesetJSON, "error.json", changeset: changeset)
    end
  end
end
