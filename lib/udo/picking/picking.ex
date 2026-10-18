defmodule Udo.Picking do
  @moduledoc """
  The one write path for an order's status, items and money after it is placed.

  Every write runs through `mutate/3`: lock the row, normalize the items, apply
  the change, bump item versions and the order `rev`, recompute totals, save
  with `Order.pick_changeset/2`, and broadcast on `"picking:<order_id>"` only
  after the transaction commits.

  Customer rules read the current state, never a sticky flag:

    * `can_cancel?/1`: no driver has the order yet, and (restaurants) it isn't placed at the
      restaurant yet
    * `can_edit_item?/2`: a pending line, before any shopper holds the order
    * `shopper_state/1`: "assigned" | "finding" (released, waiting) | "none"
  """

  import Ecto.Query, warn: false
  require Logger

  alias Udo.Repo
  alias Udo.Orders.{Order, Status}
  alias Udo.Picking.{Items, Totals}

  @pubsub Udo.PubSub

  def topic(order_id), do: "picking:#{order_id}"

  def subscribe(order_id), do: Phoenix.PubSub.subscribe(@pubsub, topic(order_id))

  ## Rules

  @doc "Any item the shopper has put in the cart (bought state). Customer decisions don't count."
  def picked_any?(%Order{items_snapshot: items}),
    do: Enum.any?(items || [], &(Items.stringify(&1)["pick_status"] in ["found", "short"]))

  @doc """
  The customer may cancel: the order is open and no driver has it. Once U-DO has placed it at
  the restaurant (`restaurant_ordered_at`, set by the Stagehand step) it can't be cancelled
  either: the food is being made. After that only an admin cancels (`admin_cancel/2`).
  A dropped order (no driver again) can be cancelled.
  """
  def can_cancel?(%Order{status: status} = order) do
    Status.claimable?(status) and is_nil(order.shopper_id) and is_nil(order.restaurant_ordered_at)
  end

  @doc """
  Why the customer can't cancel (the apps and the web show a message for it), nil when they can:
  "restaurant_started" | "driver_assigned" | "finished".
  """
  def cancel_blocked_reason(%Order{} = order) do
    cond do
      Status.terminal?(order.status) -> "finished"
      order.restaurant_ordered_at -> "restaurant_started"
      not can_cancel?(order) -> "driver_assigned"
      true -> nil
    end
  end

  @doc "Where the customer goes when they can't cancel: nil when they can."
  def cancel_route(%Order{} = order) do
    cond do
      Status.cancelled?(order.status) -> nil
      can_cancel?(order) -> nil
      order.shopper_id -> "message_shopper"
      true -> "support"
    end
  end

  def can_edit_item?(%Order{} = order, item) do
    Status.claimable?(order.status) and is_nil(order.shopper_id) and
      (Items.stringify(item)["pick_status"] || "pending") == "pending"
  end

  def shopper_state(%Order{} = order) do
    cond do
      order.shopper_id -> "assigned"
      Status.claimable?(order.status) and order.released_at -> "finding"
      true -> "none"
    end
  end

  ## Customer actions

  @doc """
  Customer edits a line before any shopper holds the order.
  `action` is `:remove`, `:inc` or `:dec`.
  """
  def customer_edit(order_id, user, line_id, action) when action in [:remove, :inc, :dec] do
    mutate(order_id, :items_edited, fn order ->
      item = Items.find(order.items_snapshot, line_id)

      cond do
        order.user_id != user.id -> {:error, :forbidden}
        is_nil(item) -> {:error, :line_not_found}
        not can_edit_item?(order, item) -> {:error, :not_editable}
        true -> {:ok, %{items_snapshot: edit_items(order.items_snapshot, line_id, action)}}
      end
    end)
  end

  defp edit_items(items, line_id, :remove), do: Enum.reject(items, &(&1["line_id"] == line_id))

  defp edit_items(items, line_id, action) do
    Enum.map(items, fn
      %{"line_id" => ^line_id} = item ->
        qty = if action == :inc, do: item["qty"] + 1, else: max(1, item["qty"] - 1)
        Map.put(item, "qty", qty)

      item ->
        item
    end)
  end

  @doc """
  Customer cancel. Allowed while `can_cancel?/1`; otherwise
  `{:error, {:cannot_cancel, cancel_route}}`. Releases the card hold after
  commit (the sweeper retries if that fails).
  """
  def customer_cancel(order_id, user) do
    mutate(order_id, :cancelled, fn order ->
      cond do
        order.user_id != user.id -> {:error, :forbidden}
        Status.cancelled?(order.status) -> :noop
        can_cancel?(order) -> {:ok, cancel_attrs("customer", nil)}
        true -> {:error, {:cannot_cancel, cancel_route(order)}}
      end
    end)
    |> release_hold()
  end

  @doc """
  Admin cancel, from any non-terminal status. The caller checks the admin role.
  Before the driver shopped, the card hold is released after commit. After it (`late_cancel/2`),
  the customer stays charged and the worker is paid.
  """
  def admin_cancel(order_id, reason \\ nil) do
    mutate(order_id, :cancelled, fn order ->
      cond do
        Status.cancelled?(order.status) -> :noop
        Status.terminal?(order.status) -> {:error, :not_cancellable}
        true -> late_cancel(order, cancel_attrs("admin", reason))
      end
    end)
    |> release_hold()
  end

  # A cancel after the driver shopped (picked / on the way): the customer pays (the card was
  # charged at "picked") and the worker gets full pay (Udo.Payments.Payouts). Refused while the
  # card is still only held (Stripe's final tax pending, or a failed charge): the tax jobs and
  # the capture retries skip cancelled orders, so get it charged first, then cancel.
  defp late_cancel(order, attrs) do
    cond do
      (Status.rank(order.status) || 0) < 3 -> {:ok, attrs, nil}
      order.payment_intent_id && order.payment_status != "captured" -> {:error, :not_charged_yet}
      true -> {:ok, Udo.Payments.Payouts.on_finished(order, attrs), &Udo.Payments.Payouts.after_finished/1}
    end
  end

  @doc """
  Admin moves the order to `to` (any `Status` value), following the same rules
  and money steps as the apps: cancel releases the card hold, `picked` and
  `completed` capture, back to `confirmed` from `picking` releases the shopper.
  The caller checks the admin role. Every committed change logs which admin
  made it (nothing is stored).

  Options: `notify: false` skips the customer push (test orders); the order is
  still broadcast so open apps update. `reason:` becomes the cancel reason.
  """
  def admin_set_status(order_id, to, admin, opts \\ []) do
    to = to |> to_string() |> String.downcase()
    notify? = Keyword.get(opts, :notify, true)
    reason = opts[:reason] && String.slice(String.trim(opts[:reason]), 0, 500)

    if is_nil(Status.rank(to)) and not Status.cancelled?(to) do
      {:error, :unknown_status}
    else
      kind = admin_kind(to)

      tax = if to == "picked", do: final_tax_before_lock(order_id, check_open: false)

      mutate(order_id, kind, fn order ->
        with {:ok, changes, after_commit} <- admin_changes(order, to, reason, tax) do
          {:ok, changes, log_then(order.status, admin, notify?, after_commit)}
        end
      end, notify: notify?)
      |> release_hold()
    end
  end

  # Kinds the customer push already knows (Notify.message/3); anything else is silent.
  defp admin_kind("cancelled"), do: :cancelled
  defp admin_kind("picked"), do: :completed
  defp admin_kind("in_transit"), do: :in_transit
  defp admin_kind("completed"), do: :delivered
  defp admin_kind(_), do: :status_changed

  defp admin_changes(%Order{status: from} = order, to, reason, tax) do
    cond do
      Status.cancelled?(from) and Status.cancelled?(to) -> :noop
      from == to -> :noop
      not Status.advance?(from, to) -> {:error, {:invalid_move, from, to}}
      to == "cancelled" -> late_cancel(order, cancel_attrs("admin", reason))
      Status.pickable?(from) and Status.claimable?(to) -> {:ok, release_changes(order, "admin"), nil}
      to == "picking" and is_nil(order.shopper_id) -> {:error, :needs_shopper}
      to == "picked" -> finish(order, order.items_snapshot, now(), tax)
      to == "completed" ->
        {:ok, Udo.Payments.Payouts.on_finished(order, %{status: "completed", delivered_at: now()}),
         &Udo.Payments.Payouts.after_finished/1}

      true -> {:ok, %{status: to}, nil}
    end
  end

  # Runs after commit: log first, so the change is on record even if the capture fails.
  defp log_then(from, admin, notify?, after_commit) do
    fn saved ->
      Logger.info(
        "[admin] order #{saved.order_number} (#{saved.id}) status #{from} -> #{saved.status} " <>
          "by admin #{admin && admin.id}, notify: #{notify?}"
      )

      if after_commit, do: after_commit.(saved)
    end
  end

  @doc """
  The card hold is gone (expired, released elsewhere, canceled in the Stripe
  dashboard). An open order can't be paid for anymore, so it's cancelled and
  both sides are told. From picked on, the order stays and the capture fails.
  """
  def payment_lost(order_id) do
    mutate(order_id, :cancelled, fn order ->
      cond do
        order.payment_status == "canceled" and Status.cancelled?(order.status) -> :noop
        Status.cancelled?(order.status) or (Status.rank(order.status) || 0) >= 3 -> {:ok, %{payment_status: "canceled"}}
        true -> {:ok, Map.put(cancel_attrs("payment", "Payment hold released"), :payment_status, "canceled")}
      end
    end)
  end

  # A late cancel (payout set up) keeps the charge: nothing to release.
  defp release_hold({:ok, %Order{status: "cancelled", payout_status: nil} = order} = result) do
    Udo.Payments.release(order)
    result
  end

  defp release_hold(result), do: result

  defp cancel_attrs(by, reason) do
    %{
      status: "cancelled",
      cancelled_at: now(),
      cancelled_by: by,
      cancel_reason: reason && String.slice(String.trim(reason), 0, 500),
      next_deadline_at: nil
    }
  end

  ## Worker actions (the caller checks the worker is a provider)

  # Pick fields a release or an undo clears.
  @pick_keys ~w(quantity_picked weight weight_flag reason worker_note picked_at)

  # A proposed replacement; a withdraw clears these.
  @sub_keys ~w(substitute substitution_deadline substitute_picked price_diff decided_by decided_at)

  # How long the customer has to answer a replacement, and how long past that a
  # tap still counts (clock differences, the network).
  @reply_window_s 120
  @grace_s 15

  def grace_seconds, do: @grace_s

  def replacements_enabled?, do: Application.get_env(:udo, :replacements_enabled, true)

  # A release resets what only the old shopper's cart holds; the customer's
  # decisions (replaced, removed, a pending replacement) stay.
  @released_statuses ~w(picking found short out_of_stock)

  @recent_ops 20

  @doc """
  Takes the order. Repeating it by the same worker is a no-op; another
  worker's claim is `{:error, :claimed_by_other}`. A worker who already has an
  active order gets `{:error, :busy}` (one order at a time). The worker's profile
  row is locked first, so two claims at once on two orders can't both get through.
  """
  def claim(order_id, worker) do
    mutate(order_id, :claimed, fn order ->
      cond do
        order.shopper_id == worker.id ->
          :noop

        order.shopper_id ->
          {:error, :claimed_by_other}

        not Status.claimable?(order.status) ->
          {:error, :not_claimable}

        locked_busy?(worker.id) ->
          {:error, :busy}

        not Udo.Payments.payment_ok?(order) ->
          {:error, :payment_not_authorized}

        true ->
          {:ok,
           %{
             shopper_id: worker.id,
             status: "picking",
             claimed_at: order.claimed_at || now(),
             # Captured once, at the first claim; never overwritten.
             checkout_totals: order.checkout_totals || Totals.snapshot(order),
             last_pick_activity_at: now()
           }}
      end
    end)
  end

  @doc "The shopper gives the order back while picking. After picked, only an admin can reassign."
  def unclaim(order_id, worker) do
    mutate(order_id, :released, fn order ->
      cond do
        is_nil(order.shopper_id) -> :noop
        order.shopper_id != worker.id -> {:error, :claimed_by_other}
        not Status.pickable?(order.status) -> {:error, :use_admin_reassign}
        true -> {:ok, release_changes(order, "worker_unclaimed")}
      end
    end)
  end

  ## Finishing the order (the shopper)

  # Lines the shopper still has to deal with before checkout.
  @unfinished ~w(pending picking replacement_pending)
  # Lines the customer gets.
  @delivered ~w(found short replaced)

  @doc """
  The shopper is done picking. Every line must be handled: nothing pending or
  being picked, no replacement waiting for the customer, and no approved
  replacement still to put in the cart (after a hand-over). Otherwise
  `{:error, {:unfinished, line_ids}}`.

  Writes the final subtotal, tax and total, moves the order to `picked`, then
  captures the final total from the card hold (Stripe releases the rest). A
  missed capture is retried by the sweeper. Repeating it is a no-op.

  The tax is a fresh Stripe calculation for the picked basket, asked before the row
  is locked. If Stripe can't answer, the order is still `picked` but "tax pending":
  nothing is charged until `retry_tax/1` gets Stripe's answer (the sweeper and the
  admin "Retry Stripe tax now" button).

  If nothing could be found, the order is cancelled instead and the hold released.
  """
  def complete(order_id, worker, opts \\ []) do
    now = now(opts)
    tax = final_tax_before_lock(order_id, worker: worker)

    mutate(order_id, :completed, fn order ->
      items = order.items_snapshot
      open = items |> Enum.filter(&unfinished?/1) |> Enum.map(& &1["line_id"])

      cond do
        order.shopper_id != worker.id ->
          {:error, :not_your_order}

        Status.cancelled?(order.status) or (Status.rank(order.status) || 0) >= 3 ->
          :noop

        not Status.pickable?(order.status) ->
          {:error, :not_picking}

        open != [] ->
          {:error, {:unfinished, open}}

        not Enum.any?(items, &(&1["pick_status"] in @delivered)) ->
          {:ok, cancel_attrs("shopper", "None of the items were available"), &Udo.Payments.release/1}

        true ->
          finish(order, items, now, tax)
      end
    end)
  end

  # Stripe's tax for the order's basket as it is now, worked out before the row is locked
  # (never a network call while the order is locked). It carries a fingerprint of the lines:
  # if they changed by the time the lock is taken, the answer isn't used.
  #
  # Each call is billed, so Stripe is only asked when "picked" can go through: with `worker:`,
  # only for that worker's order, still being picked, every line handled and something
  # delivered (a repeated "done" tap or a wrong worker asks nothing). `check_open: false`
  # (an admin moving the order to "picked", a retry) asks even with lines still open. While
  # checkout is paused nothing is asked: `{:error, :paused}`.
  defp final_tax_before_lock(order_id, opts) do
    with {:ok, id} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, id),
         items = Items.normalize_all(order.items_snapshot),
         :ok <- worth_asking(order, items, opts),
         :ok <- if(Udo.Payments.Tax.paused?(), do: {:error, :paused}, else: :ok) do
      items = Totals.final_lines(items)

      case Udo.Payments.Checkout.final_tax(order, items) do
        {:ok, tax} -> {:ok, tax, basket_print(items)}
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp worth_asking(order, items, opts) do
    worker = opts[:worker]
    open? = Enum.any?(items, &unfinished?/1)

    cond do
      worker && (order.shopper_id != worker.id or not Status.pickable?(order.status)) -> {:error, :not_asked}
      worker && not Enum.any?(items, &(&1["pick_status"] in @delivered)) -> {:error, :not_asked}
      Keyword.get(opts, :check_open, true) and open? -> {:error, :not_asked}
      true -> :ok
    end
  end

  @doc false
  def basket_print(items), do: :erlang.phash2(Enum.map(items, &{&1["line_id"], &1["line_total"]}))

  defp finish(order, items, now, tax) do
    lines = Totals.final_lines(items)
    estimate = Totals.final(order, items, Totals.estimate_tax(order, lines))

    # The basket itself (with the estimated tax) can't be more than the card hold.
    if over_hold?(order, estimate.total_amount) do
      {:error, :over_authorization}
    else
      base = %{
        status: "picked",
        picking_completed_at: now,
        last_pick_activity_at: now,
        next_deadline_at: nil
      }

      case stripe_answer(tax, lines) do
        {:ok, stripe} ->
          {changes, after_commit} = final_tax_changes(order, items, stripe, now)
          {:ok, Map.merge(base, changes), after_commit}

        {:error, reason} ->
          {:ok, Map.merge(base, Map.merge(estimate, %{tax_details: waiting_details(order.tax_details, reason, now)})),
           &Udo.Payments.Tax.went_waiting/1}
      end
    end
  end

  defp stripe_answer({:ok, stripe, print}, lines), do: if(print == basket_print(lines), do: {:ok, stripe}, else: {:error, :basket_changed})
  defp stripe_answer({:error, reason}, _lines), do: {:error, reason}
  defp stripe_answer(_none, _lines), do: {:error, :not_asked}

  # Keys of a waiting job; cleared once the final tax is in.
  @waiting_keys ~w(todo pending_since pending_reason tries next_try_at)

  @doc false
  # The real tax: Stripe's, for the picked basket. Captured right after the commit. A total over
  # the card hold (only the tax can push it there: the basket was checked above) captures the
  # hold and records the gap as a company cost.
  def final_tax_changes(order, items, stripe, now) do
    tax = stripe.tax_cents |> Udo.Payments.cents_to_money() |> Udo.Money.new()
    totals = Totals.final(order, items, tax)
    total_cents = Udo.Payments.cents(totals.total_amount)
    capture_cents = if order.authorized_cents, do: min(total_cents, order.authorized_cents), else: total_cents
    uncovered = total_cents - capture_cents

    details =
      (order.tax_details || %{})
      |> Map.drop(@waiting_keys)
      |> Map.merge(%{"final_calculation_id" => stripe.calculation_id, "final_tax_cents" => stripe.tax_cents,
                     "expires_at" => stripe[:expires_at], "capture_cents" => capture_cents, "uncovered_cents" => uncovered})
      |> then(&if(is_nil(order.tax_details), do: Map.put(&1, "source", "legacy"), else: &1))

    summary =
      %{"type" => "picked", "at" => DateTime.to_iso8601(now),
        "checkout_total" => order.checkout_totals && order.checkout_totals["total_amount"],
        "final_total" => Udo.Money.to_string(totals.total_amount)}
      |> then(&if(uncovered > 0, do: Map.put(&1, "uncovered", Udo.Payments.cents_to_money(uncovered)), else: &1))

    if uncovered > 0 do
      Logger.warning("[tax] order #{order.order_number}: Stripe's tax puts the total #{uncovered}¢ over the card hold; capturing the hold")
    end

    {Map.merge(totals, %{tax_details: details, final_adjustments: (order.final_adjustments || []) ++ [summary]}),
     &Udo.Payments.capture/1}
  end

  # No final Stripe answer: picked, nothing charged, the estimate shown as "being finalized".
  # An address Stripe can't tax waits for an admin (`fix_address`); anything else is retried.
  defp waiting_details(details, reason, now) do
    Map.merge(details || %{"source" => "legacy"}, %{
      "todo" => Udo.Payments.Tax.todo_for(reason),
      "pending_since" => (details || %{})["pending_since"] || DateTime.to_iso8601(now),
      "pending_reason" => to_string(reason)
    })
  end

  @doc "True while a picked order waits for Stripe's tax (nothing can be captured yet)."
  def tax_pending?(order), do: Udo.Payments.Tax.waiting?(order)

  @doc """
  Asks Stripe again for a waiting order's tax (the tax tick and the admin button, both through
  `Udo.Payments.Tax`, which claims the order first). An order that isn't waiting asks nothing.
  Stripe is asked before the row lock; with its answer the order gets its final tax and is
  captured. `{:ok, order}` (also when it's no longer waiting), or `{:error, reason}` with the
  order still waiting (and its job updated: an address error moves it to `fix_address`).
  """
  def retry_tax(order_id) do
    with {:ok, id} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, id) do
      if tax_pending?(order), do: ask_again(id), else: {:ok, order}
    else
      _ -> {:error, :not_found}
    end
  end

  defp ask_again(order_id) do
    tax = final_tax_before_lock(order_id, check_open: false)

    result =
      mutate(order_id, :tax_final, fn order ->
        cond do
          not tax_pending?(order) ->
            :noop

          true ->
            case stripe_answer(tax, Totals.final_lines(order.items_snapshot)) do
              {:ok, stripe} -> final_tax_changes(order, order.items_snapshot, stripe, now()) |> then(fn {c, a} -> {:ok, c, a} end)
              {:error, reason} -> {:ok, %{tax_details: waiting_details(order.tax_details, reason, now())}}
            end
        end
      end, notify: false)

    case result do
      {:ok, order} -> if tax_pending?(order), do: {:error, waiting_reason(order)}, else: {:ok, order}
      error -> error
    end
  end

  defp waiting_reason(order) do
    String.to_existing_atom(order.tax_details["pending_reason"] || "tax_unavailable")
  rescue
    ArgumentError -> :tax_unavailable
  end

  @doc """
  Day 5 of the card hold with still no final Stripe answer (`Udo.Payments.Tax.charge_day5/1`):
  the picked basket is charged with the tax Stripe gave at checkout (capped at the hold), that
  checkout calculation is what gets recorded, and the order is marked for review. Only for
  orders with a checkout calculation: an order placed before Stripe Tax is never charged this way.
  """
  def charge_with_checkout_tax(order_id, now) do
    mutate(order_id, :tax_final, fn order ->
      d = order.tax_details || %{}

      if tax_pending?(order) and d["source"] == "stripe" and is_binary(d["calculation_id"]) and is_integer(d["tax_cents"]) do
        stripe = %{tax_cents: d["tax_cents"], calculation_id: d["calculation_id"], expires_at: nil}
        {changes, after_commit} = final_tax_changes(order, order.items_snapshot, stripe, now)
        entry = %{"type" => "day5_checkout_tax", "at" => DateTime.to_iso8601(now), "reason" => d["pending_reason"]}

        Logger.warning("[tax] order #{order.order_number}: day 5 of the card hold, charged with the checkout tax (review it)")

        {:ok,
         %{changes | tax_details: Map.merge(changes.tax_details, %{"charged_with" => "checkout_tax", "review_due" => true}),
                     final_adjustments: changes.final_adjustments ++ [entry]}, after_commit}
      else
        :noop
      end
    end, notify: false)
  end

  @doc """
  The admin's checked tax address (`Udo.Payments.Tax.check_address/3`) becomes the order's: its
  calculation is the final tax if the basket is still the one checked, then it's charged. The
  old and new address go on the order's audit list with the admin id.
  """
  def use_tax_address(order_id, %{address: address, tax: tax, print: print}, admin) do
    mutate(order_id, :tax_final, fn order ->
      items = order.items_snapshot

      cond do
        not tax_pending?(order) ->
          {:error, :not_waiting}

        basket_print(Totals.final_lines(items)) != print ->
          {:error, :basket_changed}

        true ->
          {changes, after_commit} = final_tax_changes(order, items, tax, now())
          new = Map.new(address, fn {k, v} -> {to_string(k), v} end)

          entry = %{"type" => "tax_address", "at" => DateTime.to_iso8601(now()), "by" => to_string(admin.id),
                    "old" => (order.tax_details || %{})["address"], "new" => new}

          {:ok, %{changes | tax_details: Map.put(changes.tax_details, "address", new), final_adjustments: changes.final_adjustments ++ [entry]},
           after_commit}
      end
    end, notify: false)
  end

  defp unfinished?(item) do
    item["pick_status"] in @unfinished or (item["pick_status"] == "replaced" and item["substitute_picked"] == false)
  end

  @doc "The shopper leaves the store with the order (`picked` → `in_transit`)."
  def start_delivery(order_id, worker) do
    mutate(order_id, :in_transit, fn order ->
      cond do
        order.shopper_id != worker.id -> {:error, :not_your_order}
        order.status in ["in_transit", "completed"] -> :noop
        order.status != "picked" -> {:error, :not_picked}
        true -> {:ok, %{status: "in_transit"}}
      end
    end)
  end

  @doc """
  Handed to the customer (`picked` or `in_transit` → `completed`). The chat goes
  read-only from here. Retries the capture if it hasn't gone through yet, and sets up the
  worker's payout (`Udo.Payments.Payouts.on_finished/2`).
  """
  def deliver(order_id, worker, opts \\ []) do
    now = now(opts)
    proof = delivery_proof(opts)

    mutate(order_id, :delivered, fn order ->
      cond do
        order.shopper_id != worker.id -> {:error, :not_your_order}
        order.status == "completed" -> :noop
        order.status not in ["picked", "in_transit"] -> {:error, :not_picked}
        match?({:error, _}, proof) -> proof
        true ->
          {:ok, changes} = proof
          changes = Udo.Payments.Payouts.on_finished(order, Map.merge(%{status: "completed", delivered_at: now}, changes))
          {:ok, changes, &Udo.Payments.Payouts.after_finished/1}
      end
    end)
  end

  @no_photo_reasons ~w(camera_broken no_signal other)

  # Proof of delivery from the driver app. Builds with the photo step send `proof: true`:
  # then a photo on our Cloudflare R2 is required, or a no-photo reason (flagged for
  # admin review). Old builds send nothing and deliver as before.
  #   :photo_url        - R2 URL from POST /upload/image
  #   :note             - the driver's note to the customer (optional)
  #   :no_photo_reason  - camera_broken | no_signal | other
  #   :no_photo_details - free text, required for "other"
  defp delivery_proof(opts) do
    photo = opts[:photo_url] |> blank_to_nil() |> Udo.Upload.UploadImage.stored_photo_url()
    reason = blank_to_nil(opts[:no_photo_reason])
    details = opts[:no_photo_details] |> blank_to_nil() |> cap(200)

    cond do
      photo && not Udo.Upload.UploadImage.delivery_photo?(photo) ->
        {:error, :invalid_photo}

      reason && reason not in @no_photo_reasons ->
        {:error, :invalid_no_photo_reason}

      reason == "other" and is_nil(details) ->
        {:error, :no_photo_details_required}

      opts[:proof] in [true, "true"] and is_nil(photo) and is_nil(reason) ->
        {:error, :photo_required}

      true ->
        {:ok,
         %{
           delivery_photo_url: photo,
           delivery_proof_note: opts[:note] |> blank_to_nil() |> cap(500),
           delivery_no_photo_reason: if(photo, do: nil, else: reason && Enum.join([reason | List.wrap(details)], ": "))
         }}
    end
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil

  defp cap(nil, _max), do: nil
  defp cap(text, max), do: String.slice(text, 0, max)

  defp release_changes(order, reason) do
    items =
      Enum.map(order.items_snapshot, fn item ->
        cond do
          item["pick_status"] in @released_statuses ->
            item |> Map.drop(@pick_keys) |> Map.put("pick_status", "pending")

          # The customer's decision stays, but the substitute is in the old
          # shopper's cart: the next shopper has to pick it again.
          item["pick_status"] in ["replacement_pending", "replaced"] ->
            Map.put(item, "substitute_picked", false)

          true ->
            item
        end
      end)

    %{
      items_snapshot: items,
      shopper_id: nil,
      status: "confirmed",
      released_at: now(),
      release_reason: reason
    }
  end

  @doc """
  The shopper records what happened to one line. `params` (string keys):

    * `"status"`: `found` | `short` | `out_of_stock` | `picking` | `pending` (undo,
      or withdraw a replacement the customer hasn't answered)
    * `"substitute_product_id"` with `out_of_stock`: offer that product instead; the
      customer has #{@reply_window_s}s to approve or remove it
    * `"quantity_picked"`, `"weight"` (by-weight lines), `"reason"`, `"note"`
    * `"base_version"`: the line's `version` the app last saw
    * `"client_op_id"`: unique per tap, so a retried request is applied once

  Errors that carry the current line, so the app can reconcile:
  `{:error, {:stale, item}}`, `{:error, {:decided, item}}`.
  """
  def update_item(order_id, worker, line_id, params, opts \\ []) do
    op_id = params["client_op_id"]
    now = now(opts)

    mutate(order_id, :item_updated, fn order ->
      item = Items.find(order.items_snapshot, line_id)

      cond do
        order.shopper_id != worker.id ->
          {:error, :not_your_order}

        not Status.pickable?(order.status) ->
          {:error, :not_picking}

        is_nil(item) ->
          {:error, :line_not_found}

        # A retry of a request that already landed: answer with the current state.
        op_id && op_id in (item["recent_op_ids"] || []) ->
          :noop

        params["status"] != "picking" and stale?(item, params["base_version"]) ->
          {:error, {:stale, item}}

        true ->
          with {:ok, updated} <- pick_or_propose(item, order, params, now) do
            changes = %{
              items_snapshot: put_line(order.items_snapshot, remember_op(updated, op_id), params["status"]),
              last_pick_activity_at: now()
            }

            if updated["pick_status"] == "replacement_pending" and item["pick_status"] != "replacement_pending",
              do: {:ok, changes, &announce_replacement(&1, updated)},
              else: {:ok, changes}
          end
      end
    end)
  end

  defp put_line(items, %{"line_id" => line_id} = updated, status) do
    Enum.map(items, fn
      %{"line_id" => ^line_id} -> updated
      # Only one line is "being picked" at a time.
      %{"pick_status" => "picking"} = other when status == "picking" -> Map.put(other, "pick_status", "pending")
      other -> other
    end)
  end

  defp pick_or_propose(item, order, %{"status" => "out_of_stock", "substitute_product_id" => product_id} = params, now)
       when product_id not in [nil, ""] do
    cond do
      not replacements_enabled?() ->
        {:error, :replacements_off}

      item["decided_by"] ->
        {:error, {:decided, item}}

      true ->
        case Udo.Products.substitute(order.brand_id, product_id) do
          nil ->
            {:error, :invalid_substitute}

          substitute ->
            {:ok,
             item
             |> Map.drop(@pick_keys ++ @sub_keys)
             |> Map.merge(%{
               "pick_status" => "replacement_pending",
               "substitute" => substitute,
               # The shopper is holding it.
               "substitute_picked" => true,
               "substitution_deadline" => now |> DateTime.add(@reply_window_s, :second) |> DateTime.to_iso8601(),
               "reason" => text(params["reason"], 200) || "Out of stock",
               "worker_note" => text(params["note"], 500),
               "picked_at" => DateTime.to_iso8601(now)
             })}
        end
    end
  end

  defp pick_or_propose(item, _order, params, _now), do: apply_pick(item, params)

  # A line in the order chat the customer can tap to jump to the approval card.
  defp announce_replacement(order, item) do
    shopper = Udo.Messages.display_name(Repo.get(Udo.Accounts.Profile, order.shopper_id)) || "Your shopper"
    Udo.Messages.post_system(order, item["line_id"], "#{shopper} suggested a replacement for #{item["name"]}")
    Udo.Picking.Notify.replacement(order, item)
  end

  defp stale?(_item, nil), do: false
  defp stale?(item, base), do: Items.to_int(base) != (item["version"] || 0)

  # Undo; on a replacement the customer hasn't answered, this withdraws it.
  defp apply_pick(item, %{"status" => "pending"}) do
    if item["decided_by"],
      do: {:error, {:decided, item}},
      else: {:ok, item |> Map.drop(@pick_keys ++ @sub_keys) |> Map.put("pick_status", "pending")}
  end

  # An approved replacement the shopper has to pick again (after a release).
  defp apply_pick(%{"pick_status" => "replaced"} = item, %{"status" => s}) when s in ["found", "short"],
    do: {:ok, Map.put(item, "substitute_picked", true)}

  defp apply_pick(item, %{"status" => "picking"}) do
    if item["pick_status"] in ["pending", "picking"],
      do: {:ok, Map.put(item, "pick_status", "picking")},
      else: {:ok, item}
  end

  defp apply_pick(item, %{"status" => "out_of_stock"} = params) do
    {:ok,
     item
     |> Map.drop(@pick_keys)
     |> Map.merge(%{
       "pick_status" => "out_of_stock",
       "reason" => text(params["reason"], 200) || "Out of stock",
       "worker_note" => text(params["note"], 500),
       "picked_at" => DateTime.to_iso8601(now())
     })}
  end

  defp apply_pick(%{"sold_by_weight" => true} = item, %{"status" => s} = params)
       when s in ["found", "short"] do
    qty = item["qty"] || 1

    with {:ok, weight} <- parse_weight(params["weight"]),
         :ok <- within_hard_cap(weight, qty) do
      soft_cap = Decimal.max(Decimal.mult(Decimal.new("1.5"), qty), Decimal.new(qty + 1))

      {:ok,
       item
       |> Map.drop(@pick_keys)
       |> Map.merge(%{
         "pick_status" => "found",
         "quantity_picked" => qty,
         "weight" => Decimal.to_string(weight, :normal),
         "weight_flag" => Decimal.gt?(weight, soft_cap),
         "worker_note" => text(params["note"], 500),
         "picked_at" => DateTime.to_iso8601(now())
       })}
    end
  end

  defp apply_pick(item, %{"status" => s} = params) when s in ["found", "short"] do
    qty = item["qty"] || 1
    picked = if params["quantity_picked"] in [nil, ""], do: qty, else: Items.to_int(params["quantity_picked"])

    if picked < 1 or picked > qty do
      {:error, :invalid_quantity}
    else
      # The server decides found vs short.
      {:ok,
       item
       |> Map.drop(@pick_keys)
       |> Map.merge(%{
         "pick_status" => if(picked < qty, do: "short", else: "found"),
         "quantity_picked" => picked,
         "worker_note" => text(params["note"], 500),
         "picked_at" => DateTime.to_iso8601(now())
       })}
    end
  end

  defp apply_pick(_item, _params), do: {:error, :invalid_status}

  defp parse_weight(value) do
    case value && Decimal.parse(to_string(value)) do
      {w, ""} -> if Decimal.gt?(w, 0), do: {:ok, w |> Decimal.round(3) |> Decimal.normalize()}, else: {:error, :weight_required}
      _ -> {:error, :weight_required}
    end
  end

  # Over the soft cap is allowed (flagged for the customer); this only stops typos.
  defp within_hard_cap(weight, qty) do
    hard_cap = Decimal.add(Decimal.mult(qty, 3), 2)
    if Decimal.gt?(weight, hard_cap), do: {:error, :weight_out_of_range}, else: :ok
  end

  defp remember_op(item, nil), do: item

  defp remember_op(item, op_id),
    do: Map.put(item, "recent_op_ids", Enum.take([op_id | item["recent_op_ids"] || []], @recent_ops))

  defp text(nil, _max), do: nil

  defp text(value, max) do
    case value |> to_string() |> String.trim() |> String.slice(0, max) do
      "" -> nil
      text -> text
    end
  end

  ## Replacements: the customer's answer, or the clock's

  @doc """
  The customer approves (`:approve` → `replaced`) or removes (`:remove` →
  `removed`) a proposed replacement. Repeating the same answer is a no-op.
  Accepted until the deadline plus #{@grace_s}s; later than that the line is
  removed as unanswered and the result is `{:error, {:expired, order}}`.
  """
  def review(order_id, user, line_id, action, opts \\ []) when action in [:approve, :remove] do
    now = now(opts)
    target = if action == :approve, do: "replaced", else: "removed"

    mutate(order_id, :item_updated, fn order ->
      item = Items.find(order.items_snapshot, line_id)

      cond do
        order.user_id != user.id -> {:error, :forbidden}
        is_nil(item) -> {:error, :line_not_found}
        item["pick_status"] == target and item["decided_by"] == "customer" -> :noop
        item["pick_status"] != "replacement_pending" -> {:error, {:decided, item}}
        past_deadline?(item, now) -> {:ok, %{items_snapshot: replace_line(order.items_snapshot, expire_line(item, now))}}
        true -> {:ok, %{items_snapshot: replace_line(order.items_snapshot, decide(item, target, "customer", now))}}
      end
    end)
    |> case do
      {:ok, order} ->
        if Items.find(order.items_snapshot, line_id)["decided_by"] == "timeout",
          do: {:error, {:expired, order}},
          else: {:ok, order}

      error ->
        error
    end
  end

  @doc "Removes every replacement on the order nobody answered in time. No-op if none."
  def expire(order_id, opts \\ []) do
    now = now(opts)

    mutate(order_id, :item_updated, fn order ->
      overdue = Enum.filter(order.items_snapshot, &(&1["pick_status"] == "replacement_pending" and past_deadline?(&1, now)))

      if overdue == [] or Status.cancelled?(order.status) do
        :noop
      else
        items = Enum.reduce(overdue, order.items_snapshot, &replace_line(&2, expire_line(&1, now)))
        {:ok, %{items_snapshot: items}}
      end
    end)
  end

  defp past_deadline?(item, now) do
    case DateTime.from_iso8601(item["substitution_deadline"] || "") do
      {:ok, deadline, _} -> DateTime.compare(now, DateTime.add(deadline, @grace_s, :second)) == :gt
      _ -> false
    end
  end

  defp expire_line(item, now), do: decide(item, "removed", "timeout", now)

  defp decide(item, status, by, now),
    do: Map.merge(item, %{"pick_status" => status, "decided_by" => by, "decided_at" => DateTime.to_iso8601(now)})

  defp replace_line(items, %{"line_id" => line_id} = updated),
    do: Enum.map(items, &if(&1["line_id"] == line_id, do: updated, else: &1))

  # The earliest open replacement deadline, for the sweeper's index.
  defp next_deadline(items) do
    items
    |> Enum.filter(&(&1["pick_status"] == "replacement_pending"))
    |> Enum.flat_map(fn item ->
      case DateTime.from_iso8601(item["substitution_deadline"] || "") do
        {:ok, deadline, _} -> [DateTime.truncate(deadline, :second)]
        _ -> []
      end
    end)
    |> Enum.min(DateTime, fn -> nil end)
  end

  @doc "Keeps a claim alive while the app is open. No rev bump, no broadcast."
  def touch(order_id, worker) do
    with {:ok, id} <- Ecto.UUID.cast(order_id) do
      Order
      |> where([o], o.id == ^id and o.shopper_id == ^worker.id and o.status == "picking")
      |> Repo.update_all(set: [last_pick_activity_at: now()])
    end

    :ok
  end

  ## Write path

  @doc """
  Locks the order and applies `fun`, which gets the order with normalized
  items and returns `{:ok, changes}`, `:noop` (nothing to write, e.g. a
  repeated request) or `{:error, reason}`. `{:ok, changes, after_commit}` also
  runs `after_commit.(saved_order)` once the change is committed and broadcast.
  `opts`: `notify: false` broadcasts without the customer push.

  Returns `{:ok, order}` or `{:error, reason}`. The event `kind` is broadcast
  after commit, never for a no-op.
  """
  def mutate(order_id, kind, fun, opts \\ []) do
    with {:ok, id} <- Ecto.UUID.cast(order_id) do
      Repo.transaction(fn ->
        order = lock(id) || Repo.rollback(:not_found)
        order = %{order | items_snapshot: Items.normalize_all(order.items_snapshot)}

        case fun.(order) do
          {:ok, changes} -> {:changed, save(order, changes), nil, order}
          {:ok, changes, after_commit} -> {:changed, save(order, changes), after_commit, order}
          :noop -> {:unchanged, order}
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, {:changed, order, after_commit, before}} ->
          broadcast(order, kind, Keyword.get(opts, :notify, true))
          if after_commit, do: after_commit.(order)
          if left_worker?(before, order), do: Udo.Orders.Selfie.after_order_left(before.shopper_id)
          {:ok, order}

        {:ok, {:unchanged, order}} ->
          {:ok, order}

        {:error, reason} ->
          {:error, reason}
      end
    else
      :error -> {:error, :not_found}
    end
  end

  defp lock(id), do: Order |> where([o], o.id == ^id) |> lock("FOR UPDATE") |> Repo.one()

  # The order no longer keeps its worker busy: delivered, cancelled, released or reassigned.
  # (A worker asked for a selfie mid-delivery goes offline then, Udo.Orders.Selfie.)
  defp left_worker?(%Order{shopper_id: nil}, _after), do: false

  defp left_worker?(before, after_order),
    do: after_order.shopper_id != before.shopper_id or after_order.status not in Udo.Orders.busy_statuses()

  # Locks the worker's profile row (serializes one worker's claims, see claim/2), then
  # checks for an active order.
  defp locked_busy?(worker_id) do
    Udo.Admin.AdminProfile |> where([p], p.id == ^worker_id) |> lock("FOR UPDATE") |> select([p], p.id) |> Repo.one()
    Udo.Orders.busy?(worker_id)
  end

  defp save(order, changes) do
    now = now()
    old_items = order.items_snapshot
    new_items = Map.get(changes, :items_snapshot, old_items)
    order_after = struct(order, Map.take(changes, [:claimed_at, :status, :shopper_id]))

    {items, totals} =
      Totals.apply(order_after, Items.bump_versions(old_items, new_items, now))

    # The running estimate first: the final numbers written at "picked" (Stripe's tax) win.
    attrs =
      totals
      |> Map.merge(changes)
      |> Map.merge(%{items_snapshot: items, rev: (order.rev || 0) + 1})
      |> Map.put_new(:next_deadline_at, next_deadline(items))

    # A changed basket can't cost more than the card hold (weights, replacements, edits).
    # (a pending replacement counts as approved: the hold must cover that too)
    if Map.has_key?(changes, :items_snapshot) and over_hold?(order, Totals.max_total(order_after, items)),
      do: Repo.rollback(:over_authorization)

    # The struct holds the normalized items, which can differ from what is stored
    # (new line_ids, string money); clear them so the cast always writes the list.
    order
    |> Map.put(:items_snapshot, nil)
    |> Order.pick_changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, saved} -> saved
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp over_hold?(%Order{authorized_cents: nil}, _total), do: false
  defp over_hold?(%Order{authorized_cents: held}, total), do: Udo.Payments.cents(total) > held

  defp broadcast(order, kind, notify?) do
    Phoenix.PubSub.broadcast(@pubsub, topic(order.id), {:picking_event, %{kind: kind, order: order}})

    # Other providers who had this order's chat open lose it now.
    if kind == :claimed, do: Udo.Messages.revoke(order.id)

    # Offer popups on other workers' phones close (resends stop: the order is no longer open).
    cond do
      kind == :claimed -> Udo.Orders.offer_taken(order.id, "claimed")
      Status.cancelled?(order.status) -> Udo.Orders.offer_taken(order.id, "cancelled")
      true -> :ok
    end

    # Live tracking stops here, whether or not the shopper's app is connected.
    cond do
      Status.terminal?(order.status) ->
        Udo.Tracking.broadcast_ended(order.id, order.status)
        # Open chats hide the input (and the mic) right away.
        Udo.Messages.broadcast_closed(order)

      is_nil(order.shopper_id) and kind in [:released, :status_changed] -> Udo.Tracking.broadcast_ended(order.id, "released")
      true -> :ok
    end

    if notify?, do: Udo.Picking.Notify.order_event(order, kind)
  end

  defp now(opts \\ []), do: (opts[:now] || DateTime.utc_now()) |> DateTime.truncate(:second)
end
