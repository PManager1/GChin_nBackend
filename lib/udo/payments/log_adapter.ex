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
  def refund(id, amount, _key, _metadata) do
    log(:refund, id: id, amount: amount)
    {:ok, %{"id" => "re_log", "amount" => amount}}
  end

  @impl true
  def search_intents(_query), do: {:ok, []}

  @impl true
  def create_customer(_metadata, _key) do
    log(:create_customer, [])
    {:ok, %{id: "cus_log_" <> Integer.to_string(System.unique_integer([:positive]))}}
  end

  @impl true
  def attach_card(pm_id, _customer_id) do
    log(:attach_card, id: pm_id)
    {:ok, %{id: pm_id, brand: "visa", last4: "4242", exp_month: 12, exp_year: 2034}}
  end

  @impl true
  def detach_card(pm_id) do
    log(:detach_card, id: pm_id)
    {:ok, %{id: pm_id, brand: "visa", last4: "4242", exp_month: 12, exp_year: 2034}}
  end

  # No tax: tests that care about tax set expectations on `Udo.PaymentsMock`.
  @impl true
  def calculate_tax(_request, _opts \\ []) do
    log(:calculate_tax, [])
    {:ok, %{id: "taxcalc_log_" <> Integer.to_string(System.unique_integer([:positive])), tax_cents: 0,
            shipping_tax_cents: 0, expires_at: nil, breakdown: []}}
  end

  @impl true
  def tax_line_items(_id, _opts \\ []), do: {:ok, []}

  @impl true
  def record_tax(calculation_id, _reference, _key) do
    log(:record_tax, id: calculation_id)
    {:ok, %{id: "tax_log_" <> Integer.to_string(System.unique_integer([:positive]))}}
  end

  @impl true
  def reverse_tax(transaction_id, _reference, cents, _key) do
    log(:reverse_tax, id: transaction_id, cents: cents)
    {:ok, %{id: "tax_log_" <> Integer.to_string(System.unique_integer([:positive]))}}
  end

  @impl true
  def list_refunds(_intent_id), do: {:ok, []}

  # Payouts: no worker accounts. Tests that care set expectations on `Udo.PaymentsMock`.
  @impl true
  def create_account(_metadata, _key) do
    log(:create_account, [])
    {:ok, %{id: "acct_log_" <> Integer.to_string(System.unique_integer([:positive]))}}
  end

  @impl true
  def retrieve_account(id), do: {:ok, %{id: id, payouts_enabled: false, details_submitted: false, disabled_reason: nil}}

  @impl true
  def create_account_link(id, _refresh_url, _return_url), do: {:ok, %{url: "https://connect.stripe.com/setup/log/" <> id}}

  @impl true
  def create_login_link(id), do: {:ok, %{url: "https://connect.stripe.com/express/log/" <> id}}

  @impl true
  def create_transfer(%{amount_cents: amount} = transfer, _key) do
    log(:create_transfer, amount: amount, group: transfer[:transfer_group])
    {:ok, %{id: "tr_log_" <> Integer.to_string(System.unique_integer([:positive])), amount: amount}}
  end

  @impl true
  def list_transfers(_group), do: {:ok, []}

  @impl true
  def reverse_transfer(id, amount, _key, _metadata) do
    log(:reverse_transfer, id: id, amount: amount)
    {:ok, %{id: "trr_log_" <> Integer.to_string(System.unique_integer([:positive])), amount: amount}}
  end

  @impl true
  def list_reversals(_id), do: {:ok, []}

  @impl true
  def account_balance(_id), do: {:ok, %{available_cents: 0, pending_cents: 0}}

  @impl true
  def list_payouts(_id, _limit), do: {:ok, []}

  @impl true
  def delete_customer(customer_id) do
    log(:delete_customer, id: customer_id)
    :ok
  end

  defp intent(id, status, amount, metadata, secret) do
    %{id: id, status: status, amount: amount, amount_received: 0, metadata: metadata, client_secret: secret,
      created: System.os_time(:second), latest_charge: nil}
  end

  defp log(call, details), do: Logger.debug("[payments:log] #{call} #{inspect(details)}")
end
