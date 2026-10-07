defmodule Udo.Picking.Sweeper do
  @moduledoc """
  Background jobs for live picking and card holds, every 10 seconds.

    * replacements nobody answered: removed after their deadline plus grace
    * missed voids: a cancelled order whose card is still held (the release
      after cancel failed, or the server stopped first) is released again
    * missed captures: a picked order whose card is still only held is charged again
    * orphaned holds (every 5 minutes): a card held more than 30 minutes ago
      with no order (checkout abandoned after paying) is released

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

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    schedule()
    {:ok, %{last_orphan_sweep: 0}}
  end

  @impl true
  def handle_info(:tick, state) do
    now = DateTime.utc_now()
    orphans? = DateTime.to_unix(now) - state.last_orphan_sweep >= @orphan_every_s

    state =
      try do
        sweep(now, orphans: orphans?)
        if orphans?, do: %{state | last_orphan_sweep: DateTime.to_unix(now)}, else: state
      rescue
        e ->
          Logger.error("[sweeper] #{Exception.format(:error, e, __STACKTRACE__)}")
          state
      end

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :tick, @tick_ms)

  @doc "One pass. `orphans: true` also asks Stripe for abandoned holds."
  def sweep(now \\ DateTime.utc_now(), opts \\ []) do
    expired = expire_replacements(now)
    voids = retry_voids(now)
    captures = retry_captures(now)
    orphans = if Keyword.get(opts, :orphans, true), do: release_orphans(now), else: 0
    %{expired: expired, voids: voids, captures: captures, orphans: orphans}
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
