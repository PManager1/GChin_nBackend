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
  Sends push notifications to Pro app (providers) and customer app devices.

  iOS goes straight to Apple (APNs) using the raw device token the app registers;
  Android goes through Firebase (FCM). Each side only runs when its keys are configured.
  """

  require Logger
  alias Udo.Devices

  # iOS bundle ids per app (IP = pro, IC = udo). APNs requires the topic to match the app.
  @ios_topics %{"pro" => "com.udopro.udopro", "udo" => "com.udonowapp.app"}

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
  Sends `body` to every provider logged into the Pro app (iOS + Android).
  Returns `%{total, sent, failed, ios, android, skipped}` where `skipped` counts
  devices on a platform whose push keys aren't configured.

  Options: `title`, `data` (rides along for the app to route the tap) and
  `online_only: true` (only providers whose Online switch is on), `free_only: true`
  (skip providers busy with an order), `declined_order: id` (skip providers who declined it).
  """
  def send_to_providers(body, opts \\ []) when is_binary(body) do
    devices = Devices.provider_pro_devices(Keyword.take(opts, [:online_only, :free_only, :declined_order]))
    data = Keyword.get(opts, :data, %{"type" => "admin_broadcast"})
    note = %{app: "pro", title: Keyword.get_lazy(opts, :title, &Udo.SiteVariables.company_name/0), body: body, data: data}

    by_platform = Enum.frequencies_by(devices, & &1.platform)

    Logger.info(
      "[push] Found #{length(devices)} provider device(s) on the Pro app: #{inspect(by_platform)} " <>
        "(APNs configured: #{apns_configured?()}, FCM configured: #{Application.get_env(:udo, :fcm_service_account) != nil}, " <>
        "APNs mode: #{inspect(Application.get_env(:udo, Udo.Push.APNS)[:mode])})"
    )

    results =
      devices
      |> Task.async_stream(&push_one(&1, note), max_concurrency: 50, timeout: 15_000, on_timeout: :kill_task)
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

  @doc """
  `send_to_providers/2` in the background, so a push failure never reaches the caller
  (order placing). Does nothing when no push keys are configured (dev, tests).
  """
  def notify_providers(title, body, data, opts \\ []) do
    if configured?() do
      opts = Keyword.merge(opts, title: title, data: data)
      Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> send_to_providers(body, opts) end)
    end

    :ok
  end

  @doc """
  Pushes one user's devices for `app` ("pro" or "udo") in the background.
  `data` rides along for the app to route the tap (e.g. `%{"type" => "chat",
  "order_id" => id}`). Does nothing when no push keys are configured (dev, tests).
  """
  def notify_user(user_id, app, title, body, data \\ %{}) do
    if configured?() do
      Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> send_to_user(user_id, app, title, body, data) end)
    end

    :ok
  end

  @doc "Sends now (see `notify_user/5`). Returns the per-device results."
  def send_to_user(user_id, app, title, body, data \\ %{}) do
    note = %{app: app, title: title, body: body, data: data}

    for device <- Devices.user_devices(user_id, app) do
      result = push_one(device, note)

      if result in [:unregistered, :bad_device_token], do: Devices.delete_by_token(device.token)
      if result not in [:success, :not_configured], do: Logger.warning("[push] #{app} push to user #{user_id} failed: #{inspect(result)}")

      result
    end
  end

  defp push_one(%{platform: "ios", token: token}, note) do
    if apns_configured?() do
      # Visible alert: push_type "alert" (Pigeon's default), priority 10 = deliver immediately,
      # interruption-level "active" = normal banner/lock-screen alert (never content-available/silent).
      notification =
        %{"title" => note.title, "body" => note.body}
        |> Pigeon.APNS.Notification.new(token, @ios_topics[note.app])
        |> Pigeon.APNS.Notification.put_custom(note.data)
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

  defp push_one(%{platform: "android", token: token}, note) do
    if Application.get_env(:udo, :fcm_service_account) do
      {:token, token}
      |> Pigeon.FCM.Notification.new(%{"title" => note.title, "body" => note.body}, note.data)
      |> Udo.Push.FCM.push(timeout: 10_000)
      |> Map.get(:response)
    else
      :not_configured
    end
  end

  defp push_one(_device, _note), do: :unknown_platform

  defp configured?, do: apns_configured?() or Application.get_env(:udo, :fcm_service_account) != nil

  defp apns_configured?, do: Application.get_env(:udo, Udo.Push.APNS) != nil
end
