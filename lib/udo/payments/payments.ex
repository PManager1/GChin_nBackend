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

  alias Udo.{Money, Repo}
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

  ## Lookups

  def order_for_intent(intent_id), do: intent_id && Repo.get_by(Order, payment_intent_id: intent_id)
end
