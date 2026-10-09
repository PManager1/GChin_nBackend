defmodule UdoWeb.Api.SmsHookController do
  @moduledoc "POST /api/v1/auth/sms-hook. Supabase's Send SMS hook, signed with SUPABASE_SMS_HOOK_SECRET."
  use UdoWeb, :controller

  require Logger

  def create(conn, _params) do
    case Udo.Auth.deliver_sms_otp(conn.private[:raw_body] || "", Map.new(conn.req_headers)) do
      :ok ->
        json(conn, %{})

      {:error, :invalid_signature} ->
        Logger.warning("[sms-hook] request with a bad signature refused")
        error(conn, 401, "Invalid signature")

      {:error, :rate_limited} ->
        Logger.warning("[sms-hook] per-phone hourly SMS cap reached")
        error(conn, 429, "Too many codes. Please try again in an hour.")

      {:error, reason} when reason in [:missing_phone, :missing_otp] ->
        Logger.warning("[sms-hook] #{reason}")
        error(conn, 400, "Missing phone or OTP")

      {:error, reason} ->
        Logger.error("[sms-hook] SNS send failed: #{inspect(reason)}")
        error(conn, 500, "Failed to send SMS")
    end
  end

  # The error shape Supabase Auth hooks expect.
  defp error(conn, status, message) do
    conn |> put_status(status) |> json(%{error: %{http_code: status, message: message}})
  end
end
