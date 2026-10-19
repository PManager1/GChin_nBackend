defmodule Udo.Payments.Payouts do
  @moduledoc """
  Worker pay (Stripe Connect Express). Its own file next to `Udo.Payments` (like `Tax`):
  payments.ex would pass 800 lines, and payouts are their own flow.

  When an order finishes (the worker's /deliver from IP or AP, an admin "Mark delivered", or an
  admin cancel after the driver shopped), the worker's pay is frozen on the order: base pay +
  the whole tip (`Udo.Orders.offer_pay/1`). `on_finished/2` is the one place every route goes
  through. The payout starts `on_hold` (waits for an admin's Approve) unless the "Auto-pay
  workers" switch is ON, the delivery has a photo and the worker is past the new-worker trial;
  then it's `pending` and `pay/1` sends it as a Stripe transfer from the order's charge.

  Payout status (only these moves):

      on_hold ─(Approve)─> pending ─> processing ─> paid
                                         ├─> failed ─(wait)─> processing
                                         ├─> waiting_for_account ─(bank ready)─> processing
                                         ├─> pending (card not charged yet, hold window)
                                         └─> needs_review ─(Pay now)─> processing
                                                          └─(Mark resolved)─> resolved

  `processing` is taken with the order row locked, so two runs at once can't both pay, and
  every finish only writes over `processing`. A `processing` older than 10 minutes (the server
  stopped mid-way) can be taken again. `paid` and `resolved` are final.

  Never paid twice: Stripe forgets idempotency keys after 24 hours, so before every transfer
  the order's transfer group (`order_<id>`) is looked up in Stripe. One found is the payout.

  Every money event is a `Udo.MoneyEvent` row (`actor: "system"` or the admin's id): the
  history. Admin actions carry a one-time token from their confirm box (a second click does
  nothing) and send it to Stripe in the idempotency key and `metadata[event_id]`, so "Check
  Stripe" can find what happened when the answer was lost.

  A refund or dispute after the worker is paid is U-DO's cost: the worker keeps it.
  Orders finished before payouts existed have no `payout_status` and are never paid here.
  Money is integer cents. Logs and alerts carry order numbers and amounts only.
  """

  require Logger

  import Ecto.Query

  alias Udo.{MoneyEvent, Payments, Repo, SiteVariables}
  alias Udo.Accounts.Profile
  alias Udo.Orders.Order

  @tz "America/New_York"
  @stale_s 600
  # Waits after the 1st, 2nd, ... failed try; then needs_review.
  @backoff_s [60, 300, 1_800, 7_200, 21_600]
  @max_attempts 6
  # Stripe errors a retry can't fix.
  @permanent_codes ~w(account_invalid insufficient_capabilities_for_transfer transfers_not_allowed
                      amount_too_large charge_already_refunded)
  @recent_jobs 30
  # A Stripe action with no answer is checked after this long (the button and the sweeper).
  @stuck_after_s 600
  @restaurant_wait_s 30 * 60

  defp adapter, do: Payments.adapter()

  ## Start (central)

  @doc """
  `changes` (the ones finishing the order: "completed", or "cancelled" after the driver shopped)
  with the payout added: the frozen pay, `finished_at`, and `on_hold` or `pending`.
  Unchanged for orders with no shopper or no card payment (mock orders), a payout already set
  up, or a cancel before the driver shopped. Called inside the order's locked transaction:
  the settings are read fresh, and the history row is part of the same commit.
  """
  def on_finished(%Order{} = order, changes) do
    if payable?(order, changes) do
      finished_at = changes[:delivered_at] || changes[:cancelled_at] || DateTime.utc_now()
      {status, why} = start_status(order, changes)
      pay = worker_pay_cents(order)

      record(order.id, "payout_#{status}", "system", pay, %{"why" => why})

      Map.merge(changes, %{
        worker_pay_cents: pay,
        payout_status: status,
        payout_details: %{"finished_at" => DateTime.to_iso8601(finished_at)}
      })
    else
      changes
    end
  end

  defp payable?(%Order{payout_status: nil, shopper_id: shopper, payment_intent_id: intent} = order, changes)
       when is_binary(shopper) and is_binary(intent) do
    case changes[:status] do
      "completed" -> true
      "cancelled" -> (Udo.Orders.Status.rank(order.status) || 0) >= 3
      _ -> false
    end
  end

  defp payable?(_order, _changes), do: false

  defp start_status(order, changes) do
    settings = SiteVariables.payout_settings()
    cancel? = changes[:status] == "cancelled"
    photo? = cancel? or is_binary(changes[:delivery_photo_url] || order.delivery_photo_url)

    cond do
      not settings.autopay -> {"on_hold", "autopay_off"}
      not photo? -> {"on_hold", "no_photo"}
      in_trial?(order.shopper_id, settings.trial_jobs) -> {"on_hold", "new_worker"}
      true -> {"pending", "autopay"}
    end
  end

  # The worker's first N jobs that have a payout (delivered or late-cancelled) are held.
  defp in_trial?(_worker_id, 0), do: false

  defp in_trial?(worker_id, jobs) do
    Repo.aggregate(from(o in Order, where: o.shopper_id == ^worker_id and not is_nil(o.payout_status)), :count) < jobs
  end

  @doc "Base pay + the whole tip, in cents (what the offer showed, for the order as picked)."
  def worker_pay_cents(%Order{} = order), do: order |> Udo.Orders.offer_pay() |> Map.fetch!(:total) |> Payments.cents()

  @doc "After commit for every finish: charge the card (if not yet), then pay the worker."
  def after_finished(%Order{} = order) do
    if order.status == "completed", do: Payments.capture(order)

    case order.payout_status do
      "on_hold" -> push(order, :on_hold)
      "pending" -> pay(order.id)
      _ -> :ok
    end

    :ok
  end

  ## Paying

  @doc """
  Pays one order's worker if its payout can be taken now. Returns the status it ended in, or
  `:skipped` (nothing to do, or another run has it).
  Options: `force: true` (an admin's Retry now / Pay now: no waiting, also from
  needs_review, and pays after a refund from what's left of the charge).
  """
  def pay(order_or_id, now \\ DateTime.utc_now(), opts \\ [])

  def pay(%Order{id: id}, now, opts), do: pay(id, now, opts)

  def pay(order_id, now, opts) do
    case claim(order_id, now, opts[:force] == true) do
      nil -> :skipped
      {order, from} -> run(order, from, now, opts[:force] == true)
    end
  end

  defp claim(order_id, now, force?) do
    Repo.transaction(fn ->
      order = Order |> where([o], o.id == ^order_id) |> lock("FOR UPDATE") |> Repo.one()

      if order && claimable?(order, now, force?) do
        details = Map.put(order.payout_details || %{}, "started_at", DateTime.to_iso8601(now))
        Repo.update_all(where(Order, [o], o.id == ^order.id), set: [payout_status: "processing", payout_details: details])
        {%{order | payout_status: "processing", payout_details: details}, order.payout_status}
      end
    end)
    |> case do
      {:ok, claimed} -> claimed
      _ -> nil
    end
  end

  defp claimable?(%Order{payout_status: s}, _now, _force) when s in ["pending", "waiting_for_account"], do: true
  defp claimable?(%Order{payout_status: s}, _now, true) when s in ["failed", "needs_review"], do: true
  defp claimable?(%Order{payout_status: "failed", payout_details: d}, now, _force), do: due?(d["next_try_at"], now)
  defp claimable?(%Order{payout_status: "processing", payout_details: d}, now, _force), do: stale?(d["started_at"], now)
  defp claimable?(_order, _now, _force), do: false

  defp due?(nil, _now), do: true
  defp due?(at, now), do: DateTime.compare(parse(at), now) != :gt

  defp stale?(nil, _now), do: true
  defp stale?(at, now), do: DateTime.diff(now, parse(at)) >= @stale_s

  defp parse(iso) do
    {:ok, at, _} = DateTime.from_iso8601(iso)
    at
  end

  defp run(order, from, now, force?) do
    cond do
      order.payment_status == "refunded" and not force? ->
        review(order, from, "payment_refunded", %{})

      order.payment_status in ["failed", "canceled"] ->
        review(order, from, "payment_#{order.payment_status}", %{})

      # The card isn't charged yet (e.g. waiting for Stripe's final tax): try again after.
      order.payment_status not in ["captured", "refunded"] ->
        finish(order, from, "pending", %{})

      not force? and in_hold_window?(order, now) ->
        finish(order, from, "pending", %{})

      true ->
        with_account(order, from, now)
    end
  end

  defp in_hold_window?(order, now) do
    hours = SiteVariables.payout_settings().hold_hours

    case (order.payout_details || %{})["finished_at"] do
      at when hours > 0 and is_binary(at) -> DateTime.diff(now, parse(at)) < hours * 3600
      _ -> false
    end
  end

  defp with_account(order, from, now) do
    case account_id(order.shopper_id) do
      nil ->
        finish(order, from, "waiting_for_account", %{})

      account ->
        case adapter().retrieve_account(account) do
          {:ok, %{payouts_enabled: true}} -> transfer(order, from, account, now)
          {:ok, _not_ready} -> finish(order, from, "waiting_for_account", %{})
          {:error, reason} -> fail(order, from, reason, now)
        end
    end
  end

  # The lookup first: a transfer made by an earlier try (whose answer was lost) is the payout.
  # Top-ups share the group and are told apart by their metadata.
  defp transfer(order, from, account, now) do
    group = transfer_group(order)

    case adapter().list_transfers(group) do
      {:ok, transfers} ->
        case Enum.find(transfers, &(&1[:metadata]["kind"] != "top_up")) do
          nil -> create_transfer(order, from, account, group, now)
          found -> paid(order, from, found.id, found.amount)
        end

      {:error, reason} ->
        fail(order, from, reason, now)
    end
  end

  defp create_transfer(order, from, account, group, now) do
    with {:ok, intent} <- adapter().retrieve_intent(order.payment_intent_id),
         {:ok, charge} <- charge(intent),
         {:ok, left} <- charge_left(order, intent) do
      # Stripe can't send more than the charge: pay what it allows, an admin tops up the rest.
      amount = min(order.worker_pay_cents || 0, left)

      if amount <= 0 do
        review(order, from, "nothing_left_use_top_up", %{})
      else
        transfer = %{amount_cents: amount, destination: account, source_transaction: charge, transfer_group: group,
                     metadata: %{"order_id" => order.id, "order_number" => order.order_number, "kind" => "payout"}}

        case adapter().create_transfer(transfer, "payout:#{order.id}") do
          {:ok, made} -> paid(order, from, made.id, made.amount)
          {:error, reason} -> fail(order, from, reason, now)
        end
      end
    else
      {:error, reason} -> fail(order, from, reason, now)
    end
  end

  defp charge(%{latest_charge: charge}) when is_binary(charge) and charge != "", do: {:ok, charge}
  defp charge(_intent), do: {:error, :no_charge}

  # What's left of the charge: refunds (only asked for when the order had one) come off.
  defp charge_left(%Order{payment_status: "refunded"} = order, intent) do
    with {:ok, refunds} <- adapter().list_refunds(order.payment_intent_id) do
      back = refunds |> Enum.filter(&(&1.status in ["succeeded", "pending"])) |> Enum.map(& &1.amount) |> Enum.sum()
      {:ok, max(intent.amount_received - back, 0)}
    end
  end

  defp charge_left(_order, intent), do: {:ok, intent.amount_received}

  defp paid(order, from, transfer_id, amount) do
    short = max((order.worker_pay_cents || 0) - amount, 0)
    extra = %{"paid_cents" => amount, "short_cents" => short}

    if short > 0 do
      alert(:needs_review, order, "the customer was charged less than the worker's pay. Paid #{money(amount)}, " <>
              "top up #{money(short)} by hand.")
      finish(order, from, "needs_review", Map.put(extra, "last_error", "short"), transfer_id: transfer_id)
    else
      finish(order, from, "paid", extra, transfer_id: transfer_id)
    end
  end

  defp fail(order, from, reason, now) do
    attempts = ((order.payout_details || %{})["attempts"] || 0) + 1
    code = error_code(reason)

    if permanent?(reason) or attempts >= @max_attempts do
      review(order, from, code, %{"attempts" => attempts})
    else
      wait = Enum.at(@backoff_s, attempts - 1, List.last(@backoff_s))
      Logger.warning("[payouts] order #{order.order_number}: try #{attempts} failed (#{code}), retry in #{wait}s")

      finish(order, from, "failed", %{"attempts" => attempts, "last_error" => code,
                                      "next_try_at" => now |> DateTime.add(wait) |> DateTime.to_iso8601()})
    end
  end

  defp review(order, from, code, extra) do
    alert(:needs_review, order, "the worker's payout needs review (#{error_text(code)}). Pay now or mark it resolved on /a/orders.")
    finish(order, from, "needs_review", Map.put(extra, "last_error", code))
  end

  defp permanent?({:stripe, code, _message}), do: code in @permanent_codes
  defp permanent?(reason), do: reason in [:idempotency_conflict, :not_found, :no_charge, :not_configured]

  defp error_code({:stripe, code, _message}), do: to_string(code)
  defp error_code({:network, _reason}), do: "network"
  defp error_code(reason) when is_atom(reason), do: to_string(reason)
  defp error_code(_reason), do: "other"

  # Only over our own `processing`. A real change (not "still waiting") is a history row,
  # and the worker hears about it.
  defp finish(order, from, status, extra, set \\ []) do
    details = (order.payout_details || %{}) |> Map.merge(extra) |> Map.delete("started_at")
    details = if status == "failed", do: details, else: Map.delete(details, "next_try_at")

    {count, _} =
      Repo.update_all(
        where(Order, [o], o.id == ^order.id and o.payout_status == "processing"),
        set: [payout_status: status, payout_details: details] ++ set
      )

    if count == 1 and status != from do
      record(order.id, status, "system", if(status == "paid", do: extra["paid_cents"]),
        %{"from" => from, "error" => extra["last_error"]}, stripe_id: set[:transfer_id])

      case status do
        "paid" -> push(order, :paid, extra["paid_cents"])
        "waiting_for_account" -> push(order, :waiting_for_bank)
        _ -> :ok
      end
    end

    status
  end

  @doc "The transfer group of an order's payout and top-ups (Stripe looks them up by this)."
  def transfer_group(%Order{id: id}), do: "order_#{id}"

  ## Admin actions (/a/orders; the page checks the admin role)
  #
  # Each one writes its history row first with the confirm box's token: a second click with
  # the same token finds the row and does nothing. Returns `{:ok, status_or_event}` or
  # `{:error, reason}`.

  @doc "on_hold → pending, then paid as usual."
  def approve(order_id, admin, reason, token) do
    admin_move(order_id, "approve", admin, reason, token, ["on_hold"], "pending", fn order, now -> pay(order.id, now) end)
  end

  @doc "failed / waiting_for_account: try now, without waiting."
  def retry_now(order_id, admin, reason, token) do
    admin_move(order_id, "retry", admin, reason, token, ["failed", "waiting_for_account"], nil,
      fn order, now -> pay(order.id, now, force: true) end)
  end

  @doc "needs_review: pay now (also after a refund, from what's left of the charge)."
  def pay_now(order_id, admin, reason, token) do
    admin_move(order_id, "pay_now", admin, reason, token, ["needs_review"], nil,
      fn order, now -> pay(order.id, now, force: true) end)
  end

  @doc "needs_review → resolved (the admin handled it by hand). The note is required."
  def resolve(order_id, admin, note, token) do
    admin_move(order_id, "resolve", admin, note, token, ["needs_review"], "resolved", fn _order, _now -> "resolved" end)
  end

  # In one transaction with the order row locked: the state check, the history row (a reused
  # token is refused there) and the state move. The Stripe part runs after it commits.
  defp admin_move(order_id, type, admin, reason, token, from_states, to, after_commit) do
    with :ok <- reason_given(reason) do
      Repo.transaction(fn ->
        order = Order |> where([o], o.id == ^order_id) |> lock("FOR UPDATE") |> Repo.one() || Repo.rollback(:not_found)
        if order.payout_status not in from_states, do: Repo.rollback({:not_in, order.payout_status})

        case record_admin(order, type, admin, nil, reason, token, result: "ok") do
          {:ok, _event} -> :ok
          {:error, reason} -> Repo.rollback(reason)
        end

        if to, do: Repo.update_all(where(Order, [o], o.id == ^order.id), set: [payout_status: to])
        order
      end)
      |> case do
        {:ok, order} -> {:ok, after_commit.(order, DateTime.utc_now())}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Sends extra money to the worker from U-DO's own Stripe balance (not from a customer charge).
  Checks U-DO's balance first: `{:error, {:low_balance, available_cents}}` sends nothing.
  """
  def top_up(order_id, cents, admin, reason, token) do
    with :ok <- reason_given(reason),
         :ok <- positive(cents),
         %Order{} = order <- Repo.get(Order, order_id) || {:error, :not_found},
         account when is_binary(account) <- account_id(order.shopper_id) || {:error, :no_account},
         {:ok, balance} <- adapter().account_balance(nil),
         :ok <- enough(balance.available_cents, cents),
         {:ok, event} <- record_admin(order, "top_up", admin, cents, reason, token) do
      transfer = %{amount_cents: cents, destination: account, transfer_group: transfer_group(order),
                   metadata: %{"order_id" => order.id, "event_id" => event.id, "kind" => "top_up"}}

      case adapter().create_transfer(transfer, "topup:#{order.id}:#{token}") do
        {:ok, made} ->
          fill(event, made.id, "ok")
          {:ok, made}

        {:error, {:stripe, "balance_insufficient", _}} ->
          fill(event, nil, "balance_insufficient")
          {:error, {:low_balance, balance.available_cents}}

        {:error, reason} ->
          fill(event, nil, error_code(reason))
          {:error, reason}
      end
    end
  end

  @doc """
  Takes money back from the worker (a Stripe transfer reversal). Never more than the worker
  has in Stripe right now, so their balance can't go below zero (U-DO would cover it):
  `{:error, {:low_worker_balance, cents}}` sends nothing.
  """
  def take_back(order_id, cents, admin, reason, token) do
    with :ok <- reason_given(reason),
         :ok <- positive(cents),
         %Order{transfer_id: transfer} = order when is_binary(transfer) <- Repo.get(Order, order_id) || {:error, :not_found},
         {:ok, in_stripe} <- worker_balance(order.shopper_id),
         :ok <- enough(in_stripe, cents, :low_worker_balance),
         {:ok, event} <- record_admin(order, "take_back", admin, cents, reason, token) do
      case adapter().reverse_transfer(transfer, cents, "reverse:#{order.id}:#{token}", %{"event_id" => event.id}) do
        {:ok, made} ->
          fill(event, made.id, "ok")
          {:ok, made}

        {:error, reason} ->
          code = error_code(reason)
          fill(event, nil, code)
          alert(:take_back_failed, order, "taking #{money(cents)} back from the worker failed (#{code}). Nothing was taken.")
          {:error, {:take_back_failed, code}}
      end
    else
      %Order{} -> {:error, :not_paid}
      other -> other
    end
  end

  @doc "What the worker has in Stripe now (available + pending), in cents. One Stripe call."
  def worker_balance(worker_id) do
    case account_id(worker_id) do
      nil -> {:error, :no_account}
      account -> with {:ok, b} <- adapter().account_balance(account), do: {:ok, b.available_cents + b.pending_cents}
    end
  end

  @doc "U-DO's own available Stripe balance, in cents. One Stripe call."
  def platform_balance, do: with({:ok, b} <- adapter().account_balance(nil), do: {:ok, b.available_cents})

  @doc """
  Refunds the customer, full or part (≤ what's left of the charge). Never touches the worker's
  payout. The webhook then marks the order refunded and reverses the tax.
  """
  def refund_customer(order_id, cents, admin, reason, token) do
    with :ok <- reason_given(reason),
         :ok <- positive(cents),
         %Order{payment_intent_id: intent} = order when is_binary(intent) <- Repo.get(Order, order_id) || {:error, :not_found},
         true <- order.payment_status in ["captured", "refunded"] || {:error, :not_charged},
         {:ok, left} <- refundable_cents(order),
         :ok <- enough(left, cents, :over_charge),
         {:ok, event} <- record_admin(order, "refund", admin, cents, reason, token) do
      case adapter().refund(intent, cents, "refund:#{order.id}:#{token}", %{"event_id" => event.id, "order_id" => order.id}) do
        {:ok, made} ->
          fill(event, made["id"], "ok")
          {:ok, made}

        {:error, reason} ->
          fill(event, nil, error_code(reason))
          {:error, reason}
      end
    else
      %Order{} -> {:error, :not_charged}
      other -> other
    end
  end

  @doc "How much of the order's charge can still be refunded, in cents."
  def refundable_cents(%Order{} = order) do
    with {:ok, refunds} <- adapter().list_refunds(order.payment_intent_id) do
      back = refunds |> Enum.filter(&(&1.status in ["succeeded", "pending"])) |> Enum.map(& &1.amount) |> Enum.sum()
      {:ok, max(Payments.capture_cents(order) - back, 0)}
    end
  end

  defp reason_given(reason) when is_binary(reason), do: if(String.trim(reason) == "", do: {:error, :reason_required}, else: :ok)
  defp reason_given(_), do: {:error, :reason_required}

  defp positive(cents) when is_integer(cents) and cents > 0, do: :ok
  defp positive(_), do: {:error, :bad_amount}

  defp enough(have, want, error \\ :low_balance)
  defp enough(have, want, _error) when have >= want, do: :ok
  defp enough(have, _want, error), do: {:error, {error, have}}

  ## Check Stripe (a history row whose Stripe answer was lost)

  @doc """
  Looks up in Stripe what a history row with no result really did (by `metadata[event_id]`):
  found → fills `stripe_id` + "ok"; not found (and the row is older than 10 minutes, so the
  call can't still be on its way) → "not_sent", and the admin can try again with a new box.
  Returns `{:ok, result}` or `{:error, reason}`.
  """
  def check_stripe(event_id, now \\ DateTime.utc_now()) do
    with %MoneyEvent{result: nil, order_id: order_id} = event when is_binary(order_id) <- Repo.get(MoneyEvent, event_id) || {:error, :not_found},
         %Order{} = order <- Repo.get(Order, order_id),
         {:ok, found} <- find_in_stripe(event, order) do
      result =
        cond do
          found -> "ok"
          DateTime.diff(now, event.inserted_at) >= @stuck_after_s -> "not_sent"
          true -> nil
        end

      if result do
        fill(event, found, result)
        {:ok, result}
      else
        {:error, :too_soon}
      end
    else
      %MoneyEvent{} -> {:error, :already_checked}
      nil -> {:error, :not_found}
      error -> error
    end
  end

  defp find_in_stripe(%MoneyEvent{type: "top_up", id: id}, order) do
    with {:ok, transfers} <- adapter().list_transfers(transfer_group(order)), do: {:ok, found_id(transfers, id)}
  end

  defp find_in_stripe(%MoneyEvent{type: "take_back", id: id}, %Order{transfer_id: transfer}) when is_binary(transfer) do
    with {:ok, reversals} <- adapter().list_reversals(transfer), do: {:ok, found_id(reversals, id)}
  end

  defp find_in_stripe(%MoneyEvent{type: "refund", id: id}, %Order{payment_intent_id: intent}) when is_binary(intent) do
    with {:ok, refunds} <- adapter().list_refunds(intent), do: {:ok, found_id(refunds, id)}
  end

  defp find_in_stripe(_event, _order), do: {:error, :nothing_to_check}

  defp found_id(items, event_id), do: Enum.find_value(items, &((&1[:metadata] || %{})["event_id"] == event_id && &1.id))

  ## Sweeper

  @doc """
  Payouts that are due: pending (card charged, hold window over), failed past their wait, and
  stale processing. Returns how many ended paid.
  """
  def retry_due(now \\ DateTime.utc_now()) do
    # DateTimes, not ISO strings: `?::timestamptz` makes Postgres type the parameter as
    # timestamptz, and Postgrex refuses a string there.
    stale = DateTime.add(now, -@stale_s)
    window = DateTime.add(now, -SiteVariables.payout_settings().hold_hours * 3600)

    Order
    |> where(
      [o],
      (o.payout_status == "pending" and o.payment_status in ["captured", "refunded", "failed", "canceled"] and
         fragment("coalesce((?->>'finished_at')::timestamptz, '-infinity') <= ?::timestamptz", o.payout_details, ^window)) or
        (o.payout_status == "failed" and fragment("(?->>'next_try_at')::timestamptz <= ?::timestamptz", o.payout_details, ^now)) or
        (o.payout_status == "processing" and fragment("(?->>'started_at')::timestamptz < ?::timestamptz", o.payout_details, ^stale))
    )
    |> select([o], o.id)
    |> limit(100)
    |> Repo.all()
    |> Enum.count(&(pay(&1, now) == "paid"))
  end

  @doc """
  Workers with jobs waiting for their Stripe account: asks Stripe once per worker and pays
  the ones now ready (the sweeper runs this once an hour). Returns how many ended paid.
  """
  def retry_waiting(now \\ DateTime.utc_now()) do
    Order
    |> where([o], o.payout_status == "waiting_for_account" and not is_nil(o.shopper_id))
    |> distinct(true)
    |> select([o], o.shopper_id)
    |> limit(100)
    |> Repo.all()
    |> Enum.filter(&ready?/1)
    |> Enum.map(&pay_waiting(&1, now))
    |> Enum.sum()
  end

  @doc "Pays every job of this worker that waits for the account. Returns how many ended paid."
  def pay_waiting(worker_id, now \\ DateTime.utc_now()) do
    Order
    |> where([o], o.shopper_id == ^worker_id and o.payout_status == "waiting_for_account")
    |> select([o], o.id)
    |> Repo.all()
    |> Enum.count(&(pay(&1, now) == "paid"))
  end

  @doc "History rows whose Stripe answer was lost, older than 10 minutes: checked in Stripe."
  def check_stuck(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@stuck_after_s)

    from(e in MoneyEvent,
      where: is_nil(e.result) and e.type in ["top_up", "take_back", "refund"] and e.inserted_at < ^cutoff,
      select: e.id,
      limit: 50
    )
    |> Repo.all()
    |> Enum.count(&match?({:ok, _}, check_stripe(&1, now)))
  end

  @doc """
  Restaurant orders placed at the restaurant that still have no driver after 30 minutes: one
  alert each (the food is made; a full refund is likely, U-DO eats the food cost).
  """
  def alert_restaurant_no_driver(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@restaurant_wait_s)

    claimable = Udo.Orders.Status.claimable_statuses()

    from(o in Order,
      as: :order,
      where: not is_nil(o.restaurant_ordered_at) and o.restaurant_ordered_at < ^cutoff and is_nil(o.shopper_id) and
               o.status in ^claimable,
      where: not exists(from(e in MoneyEvent, where: e.order_id == parent_as(:order).id and e.type == "restaurant_no_driver")),
      limit: 50
    )
    |> Repo.all()
    |> Enum.count(fn order ->
      record(order.id, "restaurant_no_driver", "system", nil, %{})
      alert(:needs_review, order, "the restaurant made the food 30+ minutes ago and no driver has it. A full refund is likely.")
    end)
  end

  ## The worker's Stripe account

  defp account_id(worker_id) do
    case Repo.one(from(p in Profile, where: p.id == ^worker_id, select: p.stripe_connected_acct_id)) do
      id when is_binary(id) and id != "" -> id
      _ -> nil
    end
  end

  defp ready?(worker_id) do
    with account when is_binary(account) <- account_id(worker_id),
         {:ok, %{payouts_enabled: true}} <- adapter().retrieve_account(account) do
      true
    else
      _ -> false
    end
  end

  @doc """
  The worker's Express account id, made once. A lock per worker means two quick taps make
  one account (the idempotency key covers a retry within Stripe's 24 hours as well).
  """
  def ensure_account(worker_id) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", ["payout_account:" <> worker_id])

      case account_id(worker_id) do
        nil ->
          case adapter().create_account(%{"app" => "udo", "user_id" => worker_id}, "acct:#{worker_id}") do
            {:ok, %{id: id}} ->
              %Profile{id: worker_id, stripe_connected_acct_id: id}
              |> Repo.insert!(on_conflict: {:replace, [:stripe_connected_acct_id, :updated_at]}, conflict_target: :id)

              id

            {:error, reason} ->
              Repo.rollback(reason)
          end

        id ->
          id
      end
    end)
  end

  @doc "Stripe's onboarding page for the worker (making the account first if needed): `{:ok, url}`."
  def onboarding_link(worker_id, refresh_url, return_url) do
    with {:ok, account} <- ensure_account(worker_id),
         {:ok, %{url: url}} <- adapter().create_account_link(account, refresh_url, return_url),
         do: {:ok, url}
  end

  @doc "A one-time link to the worker's Stripe Express dashboard: `{:ok, url}` or `{:error, :no_account}`."
  def dashboard_link(worker_id) do
    case account_id(worker_id) do
      nil -> {:error, :no_account}
      account -> with {:ok, %{url: url}} <- adapter().create_login_link(account), do: {:ok, url}
    end
  end

  ## Settings (/a/orders switch, /a/sitesettings numbers): every change is a history row

  @doc "Turns \"Auto-pay workers\" on or off. Turning it on never pays held orders."
  def set_autopay(on?, admin) do
    old = SiteVariables.payout_settings().autopay

    Repo.transaction(fn ->
      :ok = SiteVariables.put_switch("worker_autopay", on?, admin.id)
      record(nil, "setting_changed", to_string(admin.id), nil, %{"setting" => "worker_autopay", "old" => old, "new" => on?})
    end)

    :ok
  end

  @doc "Saves `payout_hold_hours` or `new_worker_held_jobs` from the form: `:ok` or `{:error, reason}`."
  def set_number(key, raw, admin) do
    with {:ok, n} <- SiteVariables.parse_payout_number(key, raw) do
      old = Map.fetch!(SiteVariables.payout_settings(), if(key == "payout_hold_hours", do: :hold_hours, else: :trial_jobs))

      if old != n do
        Repo.transaction(fn ->
          :ok = SiteVariables.put_payout_number(key, n)
          record(nil, "setting_changed", to_string(admin.id), nil, %{"setting" => key, "old" => old, "new" => n})
        end)
      end

      :ok
    end
  end

  @doc "The latest settings changes (newest first)."
  def setting_changes(limit \\ 10) do
    Repo.all(from(e in MoneyEvent, where: e.type == "setting_changed", order_by: [desc: e.inserted_at], limit: ^limit))
  end

  ## History

  @doc "One order's history, oldest first (the payout box)."
  def history(order_id), do: Repo.all(from(e in MoneyEvent, where: e.order_id == ^order_id, order_by: [asc: e.inserted_at]))

  @doc "How many payouts wait for an admin: `%{\"on_hold\" => n, \"needs_review\" => m}`."
  def open_counts do
    from(o in Order, where: o.payout_status in ["on_hold", "needs_review"], group_by: o.payout_status,
      select: {o.payout_status, count(o.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp record(order_id, type, actor, cents, details, opts \\ []) do
    Repo.insert!(%MoneyEvent{order_id: order_id, type: type, actor: actor, cents: cents, details: details,
                             stripe_id: opts[:stripe_id], result: opts[:result]})
  end

  # The token's unique index: a second click with the same token is refused here.
  defp record_admin(order, type, admin, cents, reason, token, opts \\ []) do
    %MoneyEvent{order_id: order.id, type: type, actor: to_string(admin.id), cents: cents, reason: String.trim(reason),
                token: token, result: opts[:result]}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:token, name: :money_events_token_index)
    |> Repo.insert()
    |> case do
      {:ok, event} ->
        Logger.info("[payouts] #{type} on order #{order.order_number} by admin #{admin.id}")
        {:ok, event}

      {:error, _changeset} ->
        {:error, :duplicate}
    end
  end

  # The trigger allows only this: an empty stripe_id / result filled once.
  defp fill(%MoneyEvent{id: id}, stripe_id, result) do
    sets = [result: result] ++ if(stripe_id, do: [stripe_id: stripe_id], else: [])
    Repo.update_all(from(e in MoneyEvent, where: e.id == ^id and is_nil(e.result)), set: sets)
    :ok
  end

  ## Telling people

  @doc false
  # An alert to Jay: always logged; email every time, a text too for the urgent ones.
  # In the background, so an email or text failure never blocks money. Order numbers and
  # amounts only.
  def alert(kind, order, text) do
    message = "Order #{order.order_number}: #{text}"
    Logger.error("[payouts] #{kind}: #{message}")

    if Application.get_env(:udo, :payout_alerts, true) do
      Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> send_alert(kind, message) end)
    end

    true
  end

  defp send_alert(kind, message) do
    Udo.Mailer.notify_admin("Payouts: #{alert_subject(kind)}", message <> "\n\n" <> SiteVariables.site_url() <> "/a/orders", nil)

    phone = SiteVariables.admin_phone()

    if kind in [:dispute, :take_back_failed] and is_binary(phone) and phone != "",
      do: Udo.Auth.SnsClient.publish(phone, "#{SiteVariables.company_name()}: #{message}")
  end

  defp alert_subject(:needs_review), do: "needs review"
  defp alert_subject(:take_back_failed), do: "take-back failed"
  defp alert_subject(:dispute), do: "customer dispute"
  defp alert_subject(:refund_after_paid), do: "refund after the worker was paid"
  defp alert_subject(kind), do: to_string(kind)

  defp push(order, kind, cents \\ nil) do
    cents = cents || order.worker_pay_cents || 0
    number = order.order_number

    {title, body} =
      case kind do
        :paid -> {"You got paid", "You got #{money(cents)} for order ##{number}."}
        :on_hold -> {"Pay waiting for approval", "Your #{money(cents)} for order ##{number} is waiting for approval."}
        :waiting_for_bank -> {"Set up payouts", "Set up payouts to get your #{money(cents)} for order ##{number}."}
      end

    Udo.Push.notify_user(order.shopper_id, "pro", title, body, %{"type" => "payout", "order_id" => order.id})
  end

  defp money(cents), do: "$" <> Payments.cents_to_money(cents)

  @doc "Plain words for a stored error code (the admin payout box)."
  def error_text("short"), do: "the customer was charged less than the pay"
  def error_text("payment_refunded"), do: "the customer was refunded before the payout"
  def error_text("nothing_left_use_top_up"), do: "nothing left of the charge: use Top up"
  def error_text("network"), do: "Stripe didn't answer"
  def error_text("no_charge"), do: "the order has no charge to pay from"
  def error_text("account_invalid"), do: "the worker's Stripe account can't receive money"
  def error_text("transfers_not_allowed"), do: "the worker's Stripe account can't receive transfers yet"
  def error_text("balance_insufficient"), do: "not enough money in Stripe"
  def error_text(code), do: code && String.replace(to_string(code), "_", " ")

  ## Earnings

  @doc """
  What the Earnings tab shows. Kept apart so the numbers never look wrong:
    * `earned`: today / this week (Monday on, New York time) / all time, from our orders;
    * `stripe`: what sits in the worker's Stripe balance (available + pending), nil if unknown;
    * `sent_to_bank`: Stripe's latest payouts to the worker's bank;
    * `jobs`: the latest jobs with their pay and a plain `status_label`.
  `payouts_ready` is false until Stripe has the worker's bank. When it's ready and jobs are
  waiting, they are paid in the background (`pay_waiting: :async`, the default; `:sync` in tests).
  """
  def earnings(worker_id, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    {today, week} = day_and_week_start(now)
    account = account_id(worker_id)
    ready = account != nil and match?({:ok, %{payouts_enabled: true}}, adapter().retrieve_account(account))

    if ready, do: pay_waiting_later(worker_id, Keyword.get(opts, :pay_waiting, :async))

    jobs = recent_jobs(worker_id)

    %{
      payouts_ready: ready,
      has_account: account != nil,
      waiting_cents: jobs |> Enum.filter(&(&1.payout_status == "waiting_for_account")) |> Enum.map(& &1.pay_cents) |> Enum.sum(),
      earned: %{
        today_cents: earned_since(worker_id, today),
        week_cents: earned_since(worker_id, week),
        all_time_cents: earned_since(worker_id, nil)
      },
      stripe: if(ready, do: balance(account)),
      sent_to_bank: if(ready, do: bank_payouts(account), else: []),
      jobs: jobs
    }
  end

  defp pay_waiting_later(worker_id, :sync), do: pay_waiting(worker_id)

  defp pay_waiting_later(worker_id, :async) do
    if Repo.exists?(from(o in Order, where: o.shopper_id == ^worker_id and o.payout_status == "waiting_for_account")),
      do: Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> pay_waiting(worker_id) end)
  end

  defp pay_waiting_later(_worker_id, _off), do: :ok

  @doc false
  # Midnight today and Monday midnight this week in New York, as UTC.
  def day_and_week_start(now) do
    date = now |> DateTime.shift_zone!(@tz) |> DateTime.to_date()
    {ny_midnight(date), ny_midnight(Date.beginning_of_week(date))}
  end

  defp ny_midnight(date), do: date |> DateTime.new!(~T[00:00:00], @tz) |> DateTime.shift_zone!("Etc/UTC")

  # Jobs with a payout (delivered or late-cancelled), by when they finished.
  defp earned_since(worker_id, since) do
    query = from(o in Order, where: o.shopper_id == ^worker_id and not is_nil(o.payout_status) and not is_nil(o.worker_pay_cents))
    query = if since, do: where(query, [o], fragment("(?->>'finished_at')::timestamptz", o.payout_details) >= ^since), else: query
    Repo.one(select(query, [o], coalesce(sum(o.worker_pay_cents), 0))) || 0
  end

  defp recent_jobs(worker_id) do
    from(o in Order,
      where: o.shopper_id == ^worker_id and not is_nil(o.payout_status) and not is_nil(o.worker_pay_cents),
      order_by: [desc: fragment("(?->>'finished_at')", o.payout_details)],
      limit: @recent_jobs
    )
    |> Repo.all()
    |> Enum.map(fn o ->
      tip = Payments.cents(o.tip || 0)

      %{order_id: o.id, order_number: o.order_number, brand_name: o.brand_name,
        finished_at: (o.payout_details || %{})["finished_at"], pay_cents: o.worker_pay_cents, tip_cents: tip,
        base_cents: max(o.worker_pay_cents - tip, 0), payout_status: o.payout_status,
        status_label: status_label(o.payout_status)}
    end)
  end

  @doc "What a worker sees for a payout status. Internal words are never shown to workers."
  def status_label("paid"), do: "Paid"
  def status_label(s) when s in ["pending", "processing", "failed"], do: "On its way"
  def status_label("on_hold"), do: "Waiting for approval"
  def status_label("waiting_for_account"), do: "Set up payouts to get paid"
  def status_label("needs_review"), do: "Being checked by U-DO"
  def status_label("resolved"), do: "Settled by U-DO"
  def status_label(_), do: nil

  defp balance(account) do
    case adapter().account_balance(account) do
      {:ok, b} -> %{available_cents: b.available_cents, pending_cents: b.pending_cents}
      {:error, _} -> nil
    end
  end

  defp bank_payouts(account) do
    case adapter().list_payouts(account, 10) do
      {:ok, payouts} -> payouts
      {:error, _} -> []
    end
  end
end
