defmodule Udo.Payments.Adapter do
  @moduledoc """
  A card processor for order holds (manual-capture payment intents).

  Amounts are integer cents in USD. Calls that change money take an
  idempotency key, so a retry is applied at most once.

  Intents come back as plain maps:
  `%{id, status, amount, amount_received, metadata, client_secret, created, latest_charge}`.

  Errors: `{:declined, message}` (the card said no),
  `{:unexpected_state, status}` (e.g. capturing an intent that's already
  canceled), `:not_found`, `:not_configured`, `{:stripe, code, message}`,
  `{:network, reason}`.
  """

  @type intent :: %{
          id: String.t(),
          status: String.t(),
          amount: non_neg_integer(),
          amount_received: non_neg_integer(),
          metadata: %{optional(String.t()) => String.t()},
          client_secret: String.t() | nil,
          created: integer(),
          latest_charge: String.t() | nil
        }

  @type error ::
          {:declined, String.t()}
          | {:unexpected_state, String.t() | nil}
          | :not_found
          | :not_configured
          | {:stripe, String.t() | nil, String.t() | nil}
          | {:network, term()}
          | :idempotency_conflict

  @doc "`opts[:idempotency_key]`: a retry with the same key and params returns the same intent."
  @callback create_intent(amount_cents :: pos_integer(), metadata :: map(), opts :: keyword()) ::
              {:ok, intent()} | {:error, error()}
  @callback retrieve_intent(id :: String.t()) :: {:ok, intent()} | {:error, error()}
  @callback capture_intent(id :: String.t(), amount_cents :: non_neg_integer(), idempotency_key :: String.t()) ::
              {:ok, intent()} | {:error, error()}
  @callback cancel_intent(id :: String.t(), idempotency_key :: String.t()) ::
              {:ok, intent()} | {:error, error()}
  @doc "Refunds part of an intent's charge. `metadata` goes on the refund (e.g. `event_id`)."
  @callback refund(id :: String.t(), amount_cents :: pos_integer(), idempotency_key :: String.t(), metadata :: map()) ::
              {:ok, map()} | {:error, error()}
  @callback search_intents(query :: String.t()) :: {:ok, [intent()]} | {:error, error()}

  # Saved cards (Account → Wallet). Cards come back as
  # `%{id, brand, last4, exp_month, exp_year}`.

  @type card :: %{
          id: String.t(),
          brand: String.t() | nil,
          last4: String.t() | nil,
          exp_month: integer() | nil,
          exp_year: integer() | nil
        }

  @callback create_customer(metadata :: map(), idempotency_key :: String.t()) :: {:ok, %{id: String.t()}} | {:error, error()}
  @callback attach_card(payment_method_id :: String.t(), customer_id :: String.t()) :: {:ok, card()} | {:error, error()}
  @callback detach_card(payment_method_id :: String.t()) :: {:ok, card()} | {:error, error()}

  # Tax (Stripe Tax, `Udo.Payments.calculate_tax/3`). A calculation request is
  # `%{lines: [%{ref, amount_cents, tax_code}], shipping: %{amount_cents, tax_code} | nil,
  # address: %{line1, city, state, postal_code, country}}`; a nil `tax_code` means the
  # account's default. Extra error: `:bad_address` (Stripe can't place the address).
  # `opts[:timeout]` is in milliseconds.

  @type tax_calculation :: %{
          id: String.t(),
          tax_cents: non_neg_integer(),
          shipping_tax_cents: non_neg_integer(),
          expires_at: integer() | nil,
          breakdown: [map()]
        }

  @callback calculate_tax(request :: map(), opts :: keyword()) :: {:ok, tax_calculation()} | {:error, error() | :bad_address}

  @doc "Every line's tax (`[%{ref, amount_cents, tax_cents}]`), all pages, or an error: never part of the list."
  @callback tax_line_items(calculation_id :: String.t(), opts :: keyword()) :: {:ok, [map()]} | {:error, error()}

  @doc "Records a calculation as a tax transaction (`reference` = order number): `{:ok, %{id}}`."
  @callback record_tax(calculation_id :: String.t(), reference :: String.t(), idempotency_key :: String.t()) ::
              {:ok, %{id: String.t()}} | {:error, error()}

  @doc "A partial reversal of `flat_cents` (tax included) after a refund: `{:ok, %{id}}`."
  @callback reverse_tax(transaction_id :: String.t(), reference :: String.t(), flat_cents :: pos_integer(), idempotency_key :: String.t()) ::
              {:ok, %{id: String.t()}} | {:error, error()}

  @doc "A payment intent's refunds, all pages: `[%{id, amount, status, created, metadata}]`."
  @callback list_refunds(intent_id :: String.t()) :: {:ok, [map()]} | {:error, error()}

  # Worker payouts (Stripe Connect Express, `Udo.Payments.Payouts`). Workers get their own
  # Express account; their pay is a transfer from the order's charge to that account.

  @doc "A new Express account for a worker: `{:ok, %{id}}`."
  @callback create_account(metadata :: map(), idempotency_key :: String.t()) :: {:ok, %{id: String.t()}} | {:error, error()}

  @doc "`{:ok, %{id, payouts_enabled, details_submitted, disabled_reason}}`."
  @callback retrieve_account(account_id :: String.t()) :: {:ok, map()} | {:error, error()}

  @doc "Stripe's onboarding page for the account: `{:ok, %{url}}`."
  @callback create_account_link(account_id :: String.t(), refresh_url :: String.t(), return_url :: String.t()) ::
              {:ok, %{url: String.t()}} | {:error, error()}

  @doc "A one-time link to the worker's Express dashboard: `{:ok, %{url}}`."
  @callback create_login_link(account_id :: String.t()) :: {:ok, %{url: String.t()}} | {:error, error()}

  @doc """
  Sends `amount_cents` to `destination`. From the charge `source_transaction` when given;
  without it, from U-DO's own Stripe balance (a top-up).
  `transfer` is `%{amount_cents, destination, source_transaction, transfer_group, metadata}`.
  """
  @callback create_transfer(transfer :: map(), idempotency_key :: String.t()) ::
              {:ok, %{id: String.t(), amount: non_neg_integer()}} | {:error, error()}

  @doc "Transfers in a transfer group (`[%{id, amount, destination, reversed, metadata}]`)."
  @callback list_transfers(transfer_group :: String.t()) :: {:ok, [map()]} | {:error, error()}

  @doc "Takes `amount_cents` of a transfer back from the worker's account: `{:ok, %{id, amount}}`."
  @callback reverse_transfer(transfer_id :: String.t(), amount_cents :: pos_integer(), idempotency_key :: String.t(), metadata :: map()) ::
              {:ok, %{id: String.t(), amount: non_neg_integer()}} | {:error, error()}

  @doc "A transfer's reversals (`[%{id, amount, metadata}]`)."
  @callback list_reversals(transfer_id :: String.t()) :: {:ok, [map()]} | {:error, error()}

  @doc "A Stripe balance in USD, a worker's account or (nil) U-DO's own: `{:ok, %{available_cents, pending_cents}}`."
  @callback account_balance(account_id :: String.t() | nil) :: {:ok, map()} | {:error, error()}

  @doc "The account's latest payouts to its bank (`[%{id, amount, status, arrival_date}]`)."
  @callback list_payouts(account_id :: String.t(), limit :: pos_integer()) :: {:ok, [map()]} | {:error, error()}
  @doc "Deletes a customer and its saved cards (account deletion)."
  @callback delete_customer(customer_id :: String.t()) :: :ok | {:error, error()}
end
