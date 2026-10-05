defmodule UdoWeb.Api.DeviceTokenController do
  use UdoWeb, :controller

  alias Udo.Devices

  # POST /api/v1/saveDeviceToken  {token, platform?, app?}
  # platform defaults to "ios" (what the iOS apps send today), app defaults to "udo" (customer app).
  def create(conn, %{"token" => token} = params) when is_binary(token) and token != "" do
    platform = params["platform"] || "ios"
    app = params["app"] || "udo"

    case Devices.register(conn.assigns.current_user, conn.assigns.session_token, token, platform, app) do
      {:ok, _device} ->
        json(conn, %{success: true})

      {:error, :session_not_found} ->
        conn |> put_status(:unauthorized) |> json(%{success: false, error: "Session not found."})

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{success: false, error: "Invalid device token.", details: errors(changeset)})
    end
  end

  def create(conn, _params) do
    conn |> put_status(:unprocessable_entity) |> json(%{success: false, error: "token is required."})
  end

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)
  end
end
