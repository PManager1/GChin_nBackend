defmodule Udo.Picking.Sweeper do
  @moduledoc """
  Background jobs for live picking and card holds, every 10 seconds.

    * replacements nobody answered: removed after their deadline plus grace
    * missed voids: a cancelled order whose card is still held (the release
      after cancel failed, or the server stopped first) is released again
    * missed captures: a picked order whose card is still only held is charged again
    * the tax tick (every 5 minutes, `Udo.Payments.Tax.run/1`): picked orders Stripe Tax didn't
      answer for are asked again (with backoff), charged orders are recorded with Stripe Tax,
      refunds are reversed, day-5 orders are charged with the checkout tax, and admins are
      alerted once per step
    * open offers: an order nobody claimed is offered to online workers again
      every 2 minutes (`Udo.Orders.resend_offers/1`)
    * orphaned holds (every 5 minutes): a card held more than 30 minutes ago
      with no order (checkout abandoned after paying) is released
    * old delivery paths (once a day): `order_tracking_geologs` rows past
      `Udo.Tracking.retention_days/0` are deleted
    * worker payouts (every minute, `Udo.Payments.Payouts`): due payouts are paid, money
      history rows whose Stripe answer was lost are checked in Stripe, restaurant orders with
      the food made and no driver after 30 minutes alert Jay; once an hour, workers waiting for
      their Stripe bank setup are checked and paid when ready
    * old worker selfies (once a day, with the old delivery paths): files older than a year
      are removed from R2 (`Udo.Orders.Selfie.purge_old/1`)
    * old voice files (every hour): removed from R2 after the voice
      `retention_days`, except reported messages and orders with evidence_hold
      (`Udo.Messages.delete_expired_voice/1`)

  Every retry uses the same idempotency key as the first try, so repeating is
  safe; `Udo.Payments` reads the intent's real status after an error so a
  retry ends instead of looping. Not started in tests: they call `sweep/1`.
  """
  use GenServer

  import Ecto.Query

  require Logger

  alias Udo.{Payments, Repo}
  alias Udo.Orders.Order

  @tick_ms 10_000
  @orphan_every_s 300
  @orphan_age_s 30 * 60
  @settle_after_s 60
  @prune_every_s 86_400
  @voice_every_s 3_600
  @tax_every_s 300
  @payouts_every_s 60
  @waiting_every_s 3_600

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    schedule()
    {:ok, %{last_orphan_sweep: 0, last_prune: 0, last_voice: 0, last_tax: 0, last_payouts: 0, last_waiting: 0}}
  end

  @impl true
  def handle_info(:tick, state) do
    now = DateTime.utc_now()
    orphans? = DateTime.to_unix(now) - state.last_orphan_sweep >= @orphan_every_s
    prune? = DateTime.to_unix(now) - state.last_prune >= @prune_every_s
    voice? = DateTime.to_unix(now) - state.last_voice >= @voice_every_s
    tax? = DateTime.to_unix(now) - state.last_tax >= @tax_every_s
    payouts? = DateTime.to_unix(now) - state.last_payouts >= @payouts_every_s
    waiting? = DateTime.to_unix(now) - state.last_waiting >= @waiting_every_s

    state =
      try do
        sweep(now, orphans: orphans?, prune: prune?, voice: voice?, tax: tax?, payouts: payouts?, waiting: waiting?)
        state = if tax?, do: %{state | last_tax: DateTime.to_unix(now)}, else: state
        state = if payouts?, do: %{state | last_payouts: DateTime.to_unix(now)}, else: state
        state = if waiting?, do: %{state | last_waiting: DateTime.to_unix(now)}, else: state
        state = if orphans?, do: %{state | last_orphan_sweep: DateTime.to_unix(now)}, else: state
        state = if voice?, do: %{state | last_voice: DateTime.to_unix(now)}, else: state
        if prune?, do: %{state | last_prune: DateTime.to_unix(now)}, else: state
      rescue
        e ->
          Logger.error("[sweeper] #{Exception.format(:error, e, __STACKTRACE__)}")
          state
      end

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :tick, @tick_ms)

  @doc """
  One pass. `orphans: true` also asks Stripe for abandoned holds; `prune: true` deletes old paths;
  `voice: true` removes expired voice files; `tax: true` runs the tax jobs (`Udo.Payments.Tax.run/1`);
  `payouts: true` runs the payout jobs; `waiting: true` checks workers waiting for their bank.
  """
  def sweep(now \\ DateTime.utc_now(), opts \\ []) do
    expired = expire_replacements(now)
    voids = retry_voids(now)
    captures = retry_captures(now)
    offers = Udo.Orders.resend_offers(now)
    declines = Udo.Orders.prune_declines(now)
    orphans = if Keyword.get(opts, :orphans, true), do: release_orphans(now), else: 0
    pruned = if Keyword.get(opts, :prune, false), do: Udo.Tracking.prune(Udo.Tracking.retention_days(), now), else: 0
    selfies = if Keyword.get(opts, :prune, false), do: Udo.Orders.Selfie.purge_old(now), else: 0
    voice = if Keyword.get(opts, :voice, false), do: Udo.Messages.delete_expired_voice(now), else: 0
    tax = if Keyword.get(opts, :tax, false), do: Payments.Tax.run(now), else: %{taxed: 0}
    payouts = if Keyword.get(opts, :payouts, false), do: payout_jobs(now), else: 0
    waiting = if Keyword.get(opts, :waiting, false), do: Payments.Payouts.retry_waiting(now), else: 0

    %{expired: expired, voids: voids, captures: captures, offers: offers, declines: declines, orphans: orphans, pruned: pruned,
      voice: voice, taxed: tax.taxed, tax: tax, payouts: payouts, waiting_paid: waiting, selfies: selfies}
  end

  # Due payouts first; the history check and the restaurant alert never stop them.
  defp payout_jobs(now) do
    paid = Payments.Payouts.retry_due(now)
    Payments.Payouts.check_stuck(now)
    Payments.Payouts.alert_restaurant_no_driver(now)
    paid
  end

  # Replacements nobody answered: removed once their deadline (plus grace) passes.
  defp expire_replacements(now) do
    cutoff = DateTime.add(now, -Udo.Picking.grace_seconds(), :second)

    Order
    |> where([o], o.next_deadline_at < ^cutoff and o.status != "cancelled")
    |> select([o], o.id)
    |> limit(100)
    |> Repo.all()
    |> Enum.count(&match?({:ok, _}, Udo.Picking.expire(&1, now: now)))
  end

  defp retry_voids(now) do
    cutoff = DateTime.add(now, -@settle_after_s, :second)

    Order
    |> where([o], o.status == "cancelled" and o.payment_status == "authorized")
    |> where([o], not is_nil(o.payment_intent_id) and o.cancelled_at < ^cutoff)
    |> limit(100)
    |> Repo.all()
    |> Enum.count(&(Payments.release(&1) == :ok))
  end

  defp retry_captures(now) do
    cutoff = DateTime.add(now, -@settle_after_s, :second)

    Order
    |> where([o], o.status in ~w(picked in_transit completed) and o.payment_status == "authorized")
    |> where([o], not is_nil(o.payment_intent_id) and o.picking_completed_at < ^cutoff)
    # Orders waiting for their final tax can't be charged yet (the tax jobs handle them).
    |> where([o], fragment("coalesce(?->>'todo', '')", o.tax_details) not in ^Payments.Tax.waiting_todos())
    |> limit(100)
    |> Repo.all()
    |> Enum.count(&(Payments.capture(&1) == :ok))
  end

  defp release_orphans(now) do
    cutoff = DateTime.to_unix(now) - @orphan_age_s

    case Payments.adapter().search_intents(Payments.held_intents_query()) do
      {:ok, intents} ->
        intents
        |> Enum.filter(&(&1.created < cutoff and is_nil(Payments.order_for_intent(&1.id))))
        |> Enum.count(fn intent ->
          case Payments.adapter().cancel_intent(intent.id, "cancel:pi:#{intent.id}") do
            {:ok, _} ->
              Logger.info("[sweeper] released abandoned hold #{intent.id} (user #{intent.metadata["user_id"]})")
              true

            {:error, reason} ->
              Logger.warning("[sweeper] couldn't release hold #{intent.id}: #{inspect(reason)}")
              false
          end
        end)

      {:error, :not_configured} ->
        0

      {:error, reason} ->
        Logger.warning("[sweeper] couldn't list held cards: #{inspect(reason)}")
        0
    end
  end
end
