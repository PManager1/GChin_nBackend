defmodule Udo.Payments.Webhook do
  @moduledoc """
  Stripe webhook events → order payment status.

  Events may arrive late, twice or out of order: a status only moves forward
  (`Udo.Payments.advances?/2`), so replays change nothing. Events for intents
  with no order (an abandoned checkout, another app on the account) are
  acknowledged and ignored, so Stripe doesn't keep retrying them.
  """

  require Logger

  alias Udo.Payments

  @tolerance_s 300

  @doc "Checks the `Stripe-Signature` header (HMAC-SHA256 over `t.payload`)."
  def verify(payload, signature_header, secret, now \\ System.os_time(:second))

  def verify(payload, header, secret, now) when is_binary(payload) and is_binary(header) and is_binary(secret) do
    parts = header |> String.split(",") |> Enum.map(&String.split(&1, "=", parts: 2))
    timestamp = Enum.find_value(parts, fn [k, v] -> k == "t" && v; _ -> nil end)
    signatures = for [k, v] <- parts, k == "v1", do: v

    with {t, ""} <- timestamp && Integer.parse(timestamp),
         true <- abs(now - t) <= @tolerance_s,
         expected = :crypto.mac(:hmac, :sha256, secret, "#{timestamp}.#{payload}") |> Base.encode16(case: :lower),
         true <- Enum.any?(signatures, &Plug.Crypto.secure_compare(&1, expected)),
         {:ok, event} <- Jason.decode(payload) do
      {:ok, event}
    else
      _ -> {:error, :invalid_signature}
    end
  end

  def verify(_payload, _header, _secret, _now), do: {:error, :invalid_signature}

  @doc "Applies one event. Always `:ok` unless the event can't be read."
  def handle(%{"type" => type, "data" => %{"object" => object}}) do
    intent_id = if type in ["charge.refunded", "charge.dispute.created"], do: object["payment_intent"], else: object["id"]

    case Payments.order_for_intent(intent_id) do
      nil ->
        Logger.debug("[stripe] #{type} for #{intent_id}: no order, ignored")
        :ok

      order ->
        apply_event(type, order)
    end
  end

  def handle(_event), do: :ok

  defp apply_event("payment_intent.amount_capturable_updated", order), do: put(order, "authorized")
  defp apply_event("payment_intent.succeeded", order), do: put(order, "captured")
  defp apply_event("payment_intent.payment_failed", order), do: put(order, "failed")
  # The tax goes back too (a reversal, recorded on the tax tick by Udo.Payments.Tax).
  # The worker keeps a payout already sent: U-DO absorbs it (Jay is alerted).
  defp apply_event("charge.refunded", order) do
    Udo.Payments.Tax.refunded(order)

    if order.payout_status == "paid",
      do: Udo.Payments.Payouts.alert(:refund_after_paid, order, "the customer was refunded after the worker was paid. U-DO covers it.")

    put(order, "refunded")
  end

  # A chargeback: the refund and Stripe's dispute fee are U-DO's (email + text to Jay).
  defp apply_event("charge.dispute.created", order) do
    Udo.Payments.Payouts.alert(:dispute, order, "the customer disputed the charge with their bank. Answer it in the Stripe Dashboard.")
    :ok
  end

  # The hold is gone: an order not yet picked can't be paid for anymore.
  defp apply_event("payment_intent.canceled", order) do
    if order.payment_status in ["captured", "refunded"], do: :ok, else: ok(Udo.Picking.payment_lost(order.id))
  end

  defp apply_event(_type, _order), do: :ok

  defp put(order, status), do: ok(Payments.put_status(order, status))

  defp ok({:ok, _}), do: :ok
  defp ok({:error, reason}), do: Logger.warning("[stripe] webhook update failed: #{inspect(reason)}")
end
