defmodule Udo.Payments do
  @moduledoc """
  Card holds for orders (Stripe, test mode until go-live).

  At checkout the customer's card is held for the order total plus a buffer
  (`config :udo, :auth_buffer`), so weighed items and approved replacements
  still fit. Picking can't push the order over that hold. On complete the
  final total is captured (Stripe releases the rest); on cancel the hold is
  released.

  `hold_cents/1` is the one place the hold amount is computed: the same
  function sizes the intent and checks it when the order is placed.
  """

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Udo.{Money, Repo}
  alias Udo.Accounts.Profile
  alias Udo.Orders.Order

  @app "udo"

  def adapter, do: Application.get_env(:udo, :payments_adapter, Udo.Payments.Stripe)

  @doc """
  The key clients confirm the card with. Nil when it's blank or the wrong mode for
  the secret key: the iOS sheet would fail with Stripe's generic "unexpected error".
  """
  def publishable_key(stripe \\ Application.get_env(:udo, :stripe, [])) do
    key = stripe[:publishable_key]

    if is_binary(key) and String.trim(key) != "" and not Udo.Payments.Guard.key_mode_mismatch?(stripe[:secret_key], key),
      do: key
  end

  @doc "Order total in cents (half-up to the cent first)."
  def cents(amount), do: amount |> Money.new() |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()

  @doc "What to hold on the card: total × (1 + buffer), rounded up to the cent."
  def hold_cents(total) do
    total
    |> Money.new()
    |> Decimal.mult(Decimal.add(1, buffer()))
    |> Decimal.mult(100)
    |> Decimal.round(0, :ceiling)
    |> Decimal.to_integer()
  end

  def buffer, do: Application.get_env(:udo, :auth_buffer, "0.15") |> Decimal.new()

  def cents_to_money(cents), do: cents |> Decimal.new() |> Decimal.div(100) |> Money.to_string()

  @doc "Metadata every hold carries; the orphan sweep finds holds by `app`."
  def metadata(user_id, brand_id, cart_ref) do
    %{"app" => @app, "user_id" => to_string(user_id), "brand_id" => to_string(brand_id || ""),
      "cart_id" => to_string(cart_ref || "")}
  end

  @doc "Stripe search for this app's holds that are still uncaptured."
  def held_intents_query, do: ~s(status:"requires_capture" AND metadata["app"]:"#{@app}")

  ## Order payment status

  @doc "Captured, canceled and refunded orders aren't held anymore."
  def payment_ok?(%Order{payment_intent_id: nil}), do: true
  def payment_ok?(%Order{payment_status: status}), do: status == "authorized"

  # Webhooks can arrive out of order; a status only moves forward.
  @rank %{"unpaid" => 0, "requires_payment" => 0, "authorized" => 1, "failed" => 2, "canceled" => 3,
          "captured" => 3, "refunded" => 4}

  def advances?(from, to), do: Map.get(@rank, to, -1) > Map.get(@rank, from || "unpaid", 0)

  @doc "Records a new payment status on the order (no-op unless it moves forward)."
  def put_status(%Order{id: id}, status) do
    Udo.Picking.mutate(id, :payment, fn order ->
      if advances?(order.payment_status, status), do: {:ok, %{payment_status: status}}, else: :noop
    end)
  end

  ## Charging

  @doc """
  Captures the order's final total from the hold; Stripe releases the rest.
  Safe to repeat (same idempotency key; a captured order is done). If the hold
  is gone (canceled or expired), the payment is marked failed and logged so
  someone can follow up with the customer.
  """
  def capture(%Order{payment_intent_id: nil}), do: :ok
  def capture(%Order{payment_status: "captured"}), do: :ok

  def capture(%Order{payment_status: "authorized"} = order) do
    case adapter().capture_intent(order.payment_intent_id, cents(order.total_amount), "capture:#{order.id}") do
      {:ok, _intent} ->
        put_status(order, "captured")
        :ok

      {:error, reason} ->
        sync_after_error(order, :capture, reason)
    end
  end

  def capture(%Order{} = order) do
    Logger.error("[payments] order #{order.order_number} can't be charged: payment is #{order.payment_status}")
    {:error, {:not_capturable, order.payment_status}}
  end

  ## Releasing a hold

  @doc """
  Releases the hold on a cancelled order. Safe to repeat (same idempotency
  key); if Stripe says the intent is already canceled that counts as done.
  Leaves the status as is on other errors, so the sweeper retries.
  """
  def release(%Order{payment_intent_id: nil}), do: :ok

  def release(%Order{payment_status: "authorized"} = order) do
    case adapter().cancel_intent(order.payment_intent_id, "cancel:#{order.id}") do
      {:ok, _intent} ->
        put_status(order, "canceled")
        :ok

      {:error, reason} ->
        sync_after_error(order, :release, reason)
    end
  end

  def release(_order), do: :ok

  @doc "Cancels a hold no order took (refused order, abandoned checkout). Only the holder's own."
  def release_orphan(intent_id, user_id) do
    with {:ok, %{status: "requires_capture", metadata: %{"user_id" => ^user_id}}} <-
           adapter().retrieve_intent(intent_id) do
      adapter().cancel_intent(intent_id, "cancel:pi:#{intent_id}")
    end
  end

  # After an error, look at the intent itself: a repeat after Stripe's 24-hour
  # idempotency window, or an action in the dashboard, must end, not loop.
  defp sync_after_error(order, action, reason) do
    case adapter().retrieve_intent(order.payment_intent_id) do
      {:ok, %{status: "canceled"}} when action == :release ->
        put_status(order, "canceled")
        :ok

      {:ok, %{status: "succeeded"}} when action == :capture ->
        put_status(order, "captured")
        :ok

      {:ok, %{status: "canceled"}} when action == :capture ->
        Logger.error("[payments] order #{order.order_number} was picked but its card hold is gone; collect payment manually")
        put_status(order, "failed")
        {:error, :hold_canceled}

      {:ok, %{status: "succeeded"}} when action == :release ->
        Logger.error("[payments] order #{order.order_number} was cancelled but its payment was captured; refund needed")
        put_status(order, "captured")
        {:error, :already_captured}

      _ ->
        Logger.warning("[payments] #{action} failed for order #{order.order_number}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  ## Saved card (one per user: Account → Wallet)
  #
  # The app makes the PaymentMethod with publishable_key/1 and sends its id here;
  # it's attached to the user's Stripe customer and kept on their profile.

  @doc "The user's saved card as the apps read it (`id, brand, last4, expMonth, expYear`), or nil."
  def saved_card(user_id) do
    case Repo.get(Profile, user_id) do
      %Profile{saved_payment_method: %{"id" => _} = card} -> card
      _ -> nil
    end
  end

  @doc "Attaches a PaymentMethod to the user's customer and makes it their saved card (replacing any old one)."
  def save_card(user_id, pm_id) when is_binary(pm_id) and pm_id != "" do
    profile = Repo.get(Profile, user_id) || %Profile{id: user_id}
    known = profile.stripe_customer_id

    with {:ok, customer} <- customer(user_id, known, pm_id),
         {:ok, customer, card} <- attach(user_id, pm_id, customer, known) do
      old = saved_card(user_id)
      saved = %{"id" => card.id, "brand" => card.brand, "last4" => card.last4, "expMonth" => card.exp_month, "expYear" => card.exp_year}

      %Profile{id: user_id, stripe_customer_id: customer, saved_payment_method: saved}
      |> Repo.insert!(on_conflict: {:replace, [:stripe_customer_id, :saved_payment_method, :updated_at]}, conflict_target: :id)

      if old && old["id"] != card.id, do: detach(old["id"])
      {:ok, saved}
    end
  end

  def save_card(_user_id, _pm_id), do: {:error, :invalid_payment_method}

  @doc "Detaches the saved card and forgets it. A card Stripe no longer has counts as deleted."
  def delete_card(user_id) do
    case saved_card(user_id) do
      nil ->
        :ok

      %{"id" => pm_id} ->
        with :ok <- detach(pm_id) do
          Repo.update_all(from(p in Profile, where: p.id == ^user_id), set: [saved_payment_method: nil])
          :ok
        end
    end
  end

  defp customer(_user_id, known, _pm_id) when is_binary(known) and known != "", do: {:ok, known}

  defp customer(user_id, _known, pm_id) do
    with {:ok, %{id: id}} <- adapter().create_customer(%{"app" => @app, "user_id" => user_id}, "customer:#{user_id}:#{pm_id}"),
         do: {:ok, id}
  end

  # A customer saved under another Stripe account (or deleted) is not found: start a new one once.
  defp attach(user_id, pm_id, customer, known) do
    case adapter().attach_card(pm_id, customer) do
      {:ok, card} ->
        {:ok, customer, card}

      {:error, :not_found} when customer == known ->
        Logger.warning("[payments] saved Stripe customer not found for user #{user_id}; creating a new one")

        with {:ok, fresh} <- customer(user_id, nil, pm_id),
             {:ok, card} <- adapter().attach_card(pm_id, fresh),
             do: {:ok, fresh, card}

      {:error, :not_found} ->
        {:error, :invalid_payment_method}

      error ->
        error
    end
  end

  defp detach(pm_id) do
    case adapter().detach_card(pm_id) do
      {:ok, _} -> :ok
      # Already gone or never attached on this account: nothing left to remove.
      {:error, :not_found} -> :ok
      {:error, {:stripe, "payment_method_unexpected_state", _}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  ## Lookups

  def order_for_intent(intent_id), do: intent_id && Repo.get_by(Order, payment_intent_id: intent_id)
end
