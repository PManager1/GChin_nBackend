defmodule Udo.Push.APNS do
  @moduledoc "Apple push dispatcher (token / .p8 auth). Configured in runtime.exs."
  use Pigeon.Dispatcher, otp_app: :udo
end

defmodule Udo.Push.FCM do
  @moduledoc "Firebase Cloud Messaging dispatcher. Configured in runtime.exs."
  use Pigeon.Dispatcher, otp_app: :udo
end

defmodule Udo.Push do
  @moduledoc """
  Sends push notifications to U-DO Pro devices.

  iOS goes straight to Apple (APNs) using the raw device token the app registers;
  Android goes through Firebase (FCM). Each side only runs when its keys are configured.
  """

  require Logger
  alias Udo.Devices

  # U-DO Pro iOS bundle id (IP project). APNs requires the topic to match the app.
  @pro_ios_topic "com.udopro.udopro"
  @title "U-DO"

  @doc "Supervision children for the configured push services (none in dev without keys)."
  def children do
    apns = if apns_configured?(), do: [Udo.Push.APNS], else: []

    fcm =
      case Application.get_env(:udo, :fcm_service_account) do
        nil ->
          []

        credentials ->
          [{Goth, name: Udo.Goth, source: {:service_account, credentials, []}}, Udo.Push.FCM]
      end

    apns ++ fcm
  end

  @doc """
  Sends `body` to every provider logged into U-DO Pro (iOS + Android).
  Returns `%{total, sent, failed, ios, android, skipped}` where `skipped` counts
  devices on a platform whose push keys aren't configured.
  """
  def send_to_providers(body) when is_binary(body) do
    devices = Devices.provider_pro_devices()

    by_platform = Enum.frequencies_by(devices, & &1.platform)

    Logger.info(
      "[push] Found #{length(devices)} provider device(s) on U-DO Pro: #{inspect(by_platform)} " <>
        "(APNs configured: #{apns_configured?()}, FCM configured: #{Application.get_env(:udo, :fcm_service_account) != nil}, " <>
        "APNs mode: #{inspect(Application.get_env(:udo, Udo.Push.APNS)[:mode])})"
    )

    results =
      devices
      |> Task.async_stream(&push_one(&1, body), max_concurrency: 50, timeout: 15_000, on_timeout: :kill_task)
      |> Enum.zip(devices)
      |> Enum.map(fn
        {{:ok, result}, device} -> {device, result}
        {{:exit, _}, device} -> {device, :timeout}
      end)

    Enum.reduce(
      results,
      %{total: length(devices), sent: 0, failed: 0, skipped: 0, ios: 0, android: 0},
      fn {device, result}, acc ->
        Logger.info("[push] #{device.platform} token #{String.slice(device.token, 0, 8)}… -> #{inspect(result)}")

        case result do
          :success ->
            acc
            |> Map.update!(:sent, &(&1 + 1))
            |> Map.update!(String.to_existing_atom(device.platform), &(&1 + 1))

          :not_configured ->
            Map.update!(acc, :skipped, &(&1 + 1))

          error ->
            Logger.warning("Push to #{device.platform} device failed: #{inspect(error)}")
            if error in [:unregistered, :bad_device_token], do: Devices.delete_by_token(device.token)
            Map.update!(acc, :failed, &(&1 + 1))
        end
      end
    )
  end

  defp push_one(%{platform: "ios", token: token}, body) do
    if apns_configured?() do
      # Visible alert: push_type "alert" (Pigeon's default), priority 10 = deliver immediately,
      # interruption-level "active" = normal banner/lock-screen alert (never content-available/silent).
      notification =
        %{"title" => @title, "body" => body}
        |> Pigeon.APNS.Notification.new(token, @pro_ios_topic)
        |> Pigeon.APNS.Notification.put_sound("default")
        |> put_in([Access.key(:payload), "aps", "interruption-level"], "active")
        |> Map.put(:priority, 10)

      Logger.info(
        "[push] APNs payload=#{Jason.encode!(notification.payload)} push_type=#{notification.push_type} " <>
          "priority=#{notification.priority} topic=#{notification.topic} " <>
          "mode=#{inspect(Application.get_env(:udo, Udo.Push.APNS)[:mode])}"
      )

      case Udo.Push.APNS.push(notification, timeout: 10_000) do
        %{response: :success} ->
          :success

        %{response: response} = result ->
          Logger.warning("[push] APNs error for #{String.slice(token, 0, 8)}…: #{inspect(response)} #{inspect(Map.get(result, :error))}")
          response
      end
    else
      :not_configured
    end
  end

  defp push_one(%{platform: "android", token: token}, body) do
    if Application.get_env(:udo, :fcm_service_account) do
      {:token, token}
      |> Pigeon.FCM.Notification.new(%{"title" => @title, "body" => body}, %{"type" => "admin_broadcast"})
      |> Udo.Push.FCM.push(timeout: 10_000)
      |> Map.get(:response)
    else
      :not_configured
    end
  end

  defp push_one(_device, _body), do: :unknown_platform

  defp apns_configured?, do: Application.get_env(:udo, Udo.Push.APNS) != nil
end
