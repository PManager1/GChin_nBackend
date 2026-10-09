defmodule Udo.Payments.Adapter do
  @moduledoc """
  A card processor for order holds (manual-capture payment intents).

  Amounts are integer cents in USD. Calls that change money take an
  idempotency key, so a retry is applied at most once.

  Intents come back as plain maps:
  `%{id, status, amount, amount_received, metadata, client_secret, created}`.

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
          created: integer()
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
  @callback refund(id :: String.t(), amount_cents :: pos_integer(), idempotency_key :: String.t()) ::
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
  @doc "Deletes a customer and its saved cards (account deletion)."
  @callback delete_customer(customer_id :: String.t()) :: :ok | {:error, error()}
end
