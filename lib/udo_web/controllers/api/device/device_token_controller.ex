defmodule UdoWeb.Api.DeviceTokenController do
  use UdoWeb, :controller

  require Logger
  alias Udo.Devices

  # POST /api/v1/saveDeviceToken  {token, platform?, app?}
  # platform defaults to "ios" (what the iOS apps send today), app defaults to "udo" (customer app).
  def create(conn, %{"token" => token} = params) when is_binary(token) and token != "" do
    platform = params["platform"] || "ios"
    app = params["app"] || "udo"
    user = conn.assigns.current_user

    Logger.info(
      "[push] saveDeviceToken from user #{user.id} (#{user.phone || user.email}): " <>
        "platform=#{platform} app=#{app} token=#{String.slice(token, 0, 8)}… (#{String.length(token)} chars)"
    )

    case Devices.register(conn.assigns.current_user, conn.assigns.session_token, token, platform, app) do
      {:ok, _device} ->
        Logger.info("[push] saveDeviceToken saved for user #{user.id}")
        json(conn, %{success: true})

      {:error, :session_not_found} ->
        Logger.warning("[push] saveDeviceToken: session row not found for user #{user.id}")
        conn |> put_status(:unauthorized) |> json(%{success: false, error: "Session not found."})

      {:error, %Ecto.Changeset{} = changeset} ->
        Logger.warning("[push] saveDeviceToken rejected: #{inspect(errors(changeset))}")
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{success: false, error: "Invalid device token.", details: errors(changeset)})
    end
  end

  def create(conn, params) do
    Logger.warning("[push] saveDeviceToken without a token, keys: #{inspect(Map.keys(params))}")
    conn |> put_status(:unprocessable_entity) |> json(%{success: false, error: "token is required."})
  end

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)
  end
end
