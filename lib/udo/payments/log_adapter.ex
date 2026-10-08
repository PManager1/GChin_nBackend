defmodule Udo.Payments.LogAdapter do
  @moduledoc """
  Stand-in processor for tests: logs each call and answers as Stripe would for
  a card that always works. Tests that care about payments set expectations on
  `Udo.PaymentsMock` instead.
  """
  @behaviour Udo.Payments.Adapter

  require Logger

  @impl true
  def create_intent(amount, metadata, _opts \\ []) do
    log(:create_intent, amount: amount)
    id = "pi_log_" <> Integer.to_string(System.unique_integer([:positive]))
    {:ok, intent(id, "requires_payment_method", amount, metadata, id <> "_secret")}
  end

  @impl true
  def retrieve_intent(id) do
    log(:retrieve_intent, id: id)
    {:error, :not_found}
  end

  @impl true
  def capture_intent(id, amount, _key) do
    log(:capture_intent, id: id, amount: amount)
    {:ok, intent(id, "succeeded", amount, %{}, nil) |> Map.put(:amount_received, amount)}
  end

  @impl true
  def cancel_intent(id, _key) do
    log(:cancel_intent, id: id)
    {:ok, intent(id, "canceled", 0, %{}, nil)}
  end

  @impl true
  def refund(id, amount, _key) do
    log(:refund, id: id, amount: amount)
    {:ok, %{"id" => "re_log", "amount" => amount}}
  end

  @impl true
  def search_intents(_query), do: {:ok, []}

  defp intent(id, status, amount, metadata, secret) do
    %{id: id, status: status, amount: amount, amount_received: 0, metadata: metadata, client_secret: secret,
      created: System.os_time(:second)}
  end

  defp log(call, details), do: Logger.debug("[payments:log] #{call} #{inspect(details)}")
end
