defmodule Udo.Payments.Tax do
  @moduledoc """
  Stripe Tax after checkout. (A file of its own: `payments.ex` and `picking.ex` are already at
  the size limit.) The tax itself always comes from `Udo.Payments.calculate_tax/3`; this module
  runs the jobs around it. Every order has at most one open tax job, `tax_details["todo"]`:

    * `"final_tax"`: "picked" got no Stripe answer (Stripe down, checkout paused, the basket
      changed meanwhile). Asked again on the tax tick, 5 min, 15 min, 1 h, then daily.
    * `"fix_address"`: Stripe can't tax the address. Never retried: an admin fixes the address
      (`check_address/3`, `use_address/3`).
    * `"record"`: charged, the Stripe tax transaction isn't recorded yet (retried).
    * `"reverse"`: refunded, the reversal isn't recorded yet (retried).
    * `"record_failed"`, `"reverse_failed"`: needs a person (an alert and the /a banner).

  Each retry is claimed with one SQL statement, so with several servers only one asks Stripe.
  Nothing here makes up a number: a charge without the final answer only happens on day 5 of
  the card hold, with the tax Stripe gave at checkout (`charge_day5/1`).

  "Pause checkout" (`paused?/0`) stops new holds and orders and every Stripe tax job except the
  day-5 charge; "Also stop day-5 charges" stops that one too.
  """

  require Logger

  import Ecto.Query

  alias Udo.{Payments, Picking, Repo, SiteVariables}
  alias Udo.Orders.Order

  @waiting ~w(final_tax fix_address)
  @needs_fix ~w(no_address bad_address)
  @failed ~w(record_failed reverse_failed)

  # Only orders this recent are retried (Stripe deletes calculations after 90 days).
  @scan_days 100
  @batch 50
  @hold_days 7
  @day5_s 5 * 86_400

  # Billed calls (Stripe Tax charges per calculation).
  @user_limit 20
  @quote_cap 800
  @admin_check_limit 3
  @max_reversals 30

  def waiting_todos, do: @waiting

  ## Waiting orders ("tax pending")

  @doc "True while a picked order waits for its final Stripe tax: nothing can be charged yet."
  def waiting?(%Order{tax_details: %{"todo" => todo}}), do: todo in @waiting
  def waiting?(_order), do: false

  @doc "The job for a Stripe error at \"picked\": an address problem waits for an admin, anything else is retried."
  def todo_for(reason), do: if(to_string(reason) in @needs_fix, do: "fix_address", else: "final_tax")

  def waiting_query do
    from o in Order, where: fragment("?->>'todo'", o.tax_details) in ^@waiting and o.status != "cancelled"
  end

  def waiting_count, do: Repo.aggregate(waiting_query(), :count)

  @doc "When the oldest waiting order started waiting (ISO), or nil."
  def waiting_since, do: waiting_query() |> select([o], fragment("min(?->>'pending_since')", o.tax_details)) |> Repo.one()

  @doc "What /a shows: waiting orders by job, orders that need a person, the day-5 review list, the switches."
  def admin_summary do
    by_todo =
      from(o in Order,
        where: not is_nil(fragment("?->>'todo'", o.tax_details)) and o.status != "cancelled",
        group_by: fragment("?->>'todo'", o.tax_details),
        select: {fragment("?->>'todo'", o.tax_details), count(o.id)}
      )
      |> Repo.all()
      |> Map.new()

    switches = SiteVariables.switches()

    %{
      final_tax: by_todo["final_tax"] || 0,
      fix_address: by_todo["fix_address"] || 0,
      failed: Enum.sum(Enum.map(@failed, &(by_todo[&1] || 0))),
      review: Repo.aggregate(review_query(), :count),
      since: waiting_since(),
      days_left: oldest_days_left(waiting_query(), DateTime.utc_now()),
      paused: switches["checkout_paused"],
      day5_stopped: switches["day5_stopped"]
    }
  end

  @doc "Days left on the card hold (holds last #{@hold_days} days from checkout)."
  def hold_days_left(%Order{inserted_at: placed}, now \\ DateTime.utc_now()),
    do: max(@hold_days - div(DateTime.diff(now, DateTime.from_naive!(placed, "Etc/UTC"), :second), 86_400), 0)

  defp oldest_days_left(query, now) do
    case query |> select([o], min(o.inserted_at)) |> Repo.one() do
      nil -> @hold_days
      placed -> hold_days_left(%Order{inserted_at: placed}, now)
    end
  end

  ## Alerts
  #
  # One incident while any order waits, kept in one `metadata` row (`tax_incident`). Each step is
  # one atomic statement, so with several servers only one sends each push: start, 1 hour in,
  # then daily, once when any hold has 2 days or less left, and "resolved".

  @incident_id "tax_incident"

  @doc "After an order started waiting (after commit): starts the incident, pushing admins once."
  def went_waiting(%Order{} = order) do
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    %{num_rows: started} =
      Repo.query!(
        """
        INSERT INTO metadata (id, type, data, inserted_at, updated_at)
        VALUES ($1, 'tax_incident', jsonb_build_object('started_at', $2::text, 'last_push_at', $2::text), now(), now())
        ON CONFLICT (id) DO NOTHING
        """,
        [@incident_id, now]
      )

    if started == 1 do
      Logger.error("[tax] orders can't be charged: no final Stripe tax at \"picked\" (first: #{order.order_number}, #{order.tax_details["pending_reason"]})")
      push_admins("Orders can't be charged", "#{waiting_text()} See /a/orders.")
    end

    :ok
  rescue
    e -> Logger.warning("[tax] couldn't record the tax incident: #{Exception.message(e)}")
  end

  @doc """
  Once per tax tick: ends the incident when nothing waits ("resolved" push), otherwise pushes
  again 1 hour after it started, then daily, and once (louder) when the oldest hold has 2 days
  or less left.
  """
  def check_incident(now \\ DateTime.utc_now()) do
    case waiting_count() do
      0 ->
        %{num_rows: ended} = Repo.query!("DELETE FROM metadata WHERE id = $1", [@incident_id])
        if ended == 1, do: push_admins("Tax is back", "Every waiting order has its tax and is being charged.")

      _count ->
        iso = DateTime.to_iso8601(now)
        days = oldest_days_left(waiting_query(), now)

        %{num_rows: hour} =
          Repo.query!(
            """
            UPDATE metadata SET data = data || jsonb_build_object('hour_sent', true, 'last_push_at', $2::text), updated_at = now()
            WHERE id = $1 AND NOT coalesce((data->>'hour_sent')::boolean, false)
              AND (data->>'started_at')::timestamptz <= $3
            """,
            [@incident_id, iso, DateTime.add(now, -3600, :second)]
          )

        %{num_rows: day} =
          if hour == 1,
            do: %{num_rows: 0},
            else:
              Repo.query!(
                """
                UPDATE metadata SET data = data || jsonb_build_object('last_push_at', $2::text), updated_at = now()
                WHERE id = $1 AND (data->>'last_push_at')::timestamptz <= $3
                """,
                [@incident_id, iso, DateTime.add(now, -86_400, :second)]
              )

        if hour + day == 1, do: push_admins("Orders still can't be charged", "#{waiting_text()} Oldest card hold: #{days} day(s) left.")

        if days <= 2 and once(@incident_id, "low_sent") do
          Logger.error("[tax] a waiting order's card hold has #{days} day(s) left")
          push_admins("Card hold runs out in #{days} day(s)", "#{waiting_text()} Fix them now or the hold expires and nothing can be charged.")
        end
    end

    :ok
  end

  defp waiting_text do
    s = admin_summary()

    [s.final_tax > 0 && "#{s.final_tax} order(s) wait for Stripe Tax.", s.fix_address > 0 && "#{s.fix_address} need a tax address.",
     s.paused && "Checkout is paused."]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  # Sets a flag on an incident row once: true for the one call that set it.
  defp once(id, flag) do
    %{num_rows: n} =
      Repo.query!(
        "UPDATE metadata SET data = data || jsonb_build_object($2::text, true), updated_at = now() WHERE id = $1 AND NOT coalesce((data->>$2::text)::boolean, false)",
        [id, flag]
      )

    n == 1
  end

  defp push_admins(title, body) do
    for id <- Repo.all(Udo.Admin.AdminUsers.admins_query()), do: Udo.Push.notify_user(to_string(id), "pro", title, body, %{"type" => "tax_pending"})
    :ok
  end

  ## Switches

  def paused?, do: SiteVariables.switches()["checkout_paused"] != nil
  def day5_stopped?, do: SiteVariables.switches()["day5_stopped"] != nil
  def strict_tax_check?, do: SiteVariables.switches()["tax_check_strict"] != nil

  @doc "What the \"Pause checkout\" confirm step shows: open orders with a held card, and the oldest hold's days left."
  def pause_preview(now \\ DateTime.utc_now()) do
    held = from(o in Order, where: o.payment_status == "authorized" and o.status != "cancelled")
    %{orders: Repo.aggregate(held, :count), days_left: oldest_days_left(held, now)}
  end

  @pause_id "pause_incident"

  @doc """
  Turns "Pause checkout" (`"checkout_paused"`), "Also stop day-5 charges" (`"day5_stopped"`)
  or "Strict tax check" (`"tax_check_strict"`) on or off. The caller checks the admin role. Logged with the admin id. Unpausing lets every
  waiting order be asked again right away.
  """
  def set_switch(key, on?, admin) when key in ["checkout_paused", "day5_stopped", "tax_check_strict"] do
    :ok = SiteVariables.put_switch(key, on?, admin.id)
    Logger.info("[admin] #{key} #{if on?, do: "on", else: "off"} by admin #{admin.id}")

    case {key, on?} do
      {"checkout_paused", true} ->
        Repo.query!(
          """
          INSERT INTO metadata (id, type, data, inserted_at, updated_at)
          VALUES ($1, 'tax_incident', jsonb_build_object('last_push_at', now()::text), now(), now())
          ON CONFLICT (id) DO NOTHING
          """,
          [@pause_id]
        )

        push_admins("Checkout is paused", "No new orders. Picked orders wait to be charged until it's back on.")

      {"checkout_paused", false} ->
        Repo.query!("DELETE FROM metadata WHERE id = $1", [@pause_id])
        retry_now_all()
        push_admins("Checkout is back on", "New orders are open again. Waiting orders are being charged.")

      _ ->
        :ok
    end

    :ok
  end

  # While paused: a push every 12 hours, and once (louder) when a held card has 2 days or less left.
  defp check_pause(now) do
    if paused?() do
      %{num_rows: again} =
        Repo.query!(
          """
          UPDATE metadata SET data = data || jsonb_build_object('last_push_at', $2::text), updated_at = now()
          WHERE id = $1 AND (data->>'last_push_at')::timestamptz <= $3
          """,
          [@pause_id, DateTime.to_iso8601(now), DateTime.add(now, -12 * 3600, :second)]
        )

      %{orders: orders, days_left: days} = pause_preview(now)
      if again == 1, do: push_admins("Checkout is still paused", "#{orders} order(s) with a held card. Oldest hold: #{days} day(s) left.")

      if days <= 2 and orders > 0 and once(@pause_id, "low_sent"),
        do: push_admins("Checkout paused: a card hold runs out in #{days} day(s)", "Unpause soon or those orders can't be charged.")
    else
      Repo.query!("DELETE FROM metadata WHERE id = $1", [@pause_id])
    end

    :ok
  end

  ## Limits on billed calls
  #
  # One `metadata` row per hour (`tax_limit:2026-10-11T14`), bumped atomically so every server
  # counts into it. Only calls that reach Stripe count (a cached answer is free). Holds,
  # "picked", retries and recording never hit the quote cap: quote spam can't block a charge.

  @doc """
  `opts[:limit]` of `Udo.Payments.calculate_tax/3`: `{:quote, user_id}`, `{:hold, user_id}`,
  `{:admin_check, order_id}` or nil (no limit). `:ok`, `{:error, :too_many_tax_checks}` (the
  user or the order is over) or `{:error, :tax_unavailable}` (quotes are over the hourly cap).
  """
  def allow_call(nil), do: :ok
  def allow_call({:quote, user_id}), do: count_call("u:#{user_id}", @user_limit, true)
  def allow_call({:hold, user_id}), do: count_call("u:#{user_id}", @user_limit, false)
  def allow_call({:admin_check, order_id}), do: count_call("o:#{order_id}", @admin_check_limit, true)

  defp count_call(key, max, quote?) do
    hour = hour_id(DateTime.utc_now())
    cap_key = if quote?, do: "quotes", else: key

    %{rows: [[own, all]]} =
      Repo.query!(
        """
        INSERT INTO metadata (id, type, data, inserted_at, updated_at)
        VALUES ($1, 'tax_limit', jsonb_build_object($2::text, 1, $3::text, 1), now(), now())
        ON CONFLICT (id) DO UPDATE SET data = metadata.data || jsonb_build_object(
            $2::text, coalesce((metadata.data->>$2::text)::int, 0) + 1,
            $3::text, coalesce((metadata.data->>$3::text)::int, 0) + 1),
          updated_at = now()
        RETURNING (data->>$2::text)::int, (data->>$3::text)::int
        """,
        [hour, key, cap_key]
      )

    cond do
      own > max -> {:error, :too_many_tax_checks}
      quote? and all > @quote_cap -> cap_reached(hour)
      true -> :ok
    end
  rescue
    e ->
      Logger.warning("[tax] couldn't count a tax call: #{Exception.message(e)}")
      :ok
  end

  defp cap_reached(hour) do
    %{num_rows: first} =
      Repo.query!(
        "INSERT INTO metadata (id, type, data, inserted_at, updated_at) VALUES ($1, 'tax_limit', '{}'::jsonb, now(), now()) ON CONFLICT (id) DO NOTHING",
        ["#{hour}:alert"]
      )

    if first == 1 do
      Logger.error("[tax] more than #{@quote_cap} tax quotes this hour: quotes are refused until the hour ends")
      push_admins("Tax quotes over the hourly cap", "More than #{@quote_cap} Stripe Tax quotes this hour. Quotes are refused; orders still go through.")
    end

    {:error, :tax_unavailable}
  end

  defp hour_id(now), do: "tax_limit:" <> String.slice(DateTime.to_iso8601(now), 0, 13)

  defp cleanup_limits do
    Repo.query!("DELETE FROM metadata WHERE type = 'tax_limit' AND updated_at < now() - interval '1 day'")
    :ok
  end

  ## Claiming a retry (one server per order)

  # One statement: due (no `next_try_at` yet counts as due) and still that job, then the next
  # try is pushed out by the backoff. `force` (the admin button) skips the wait.
  defp claim(order_id, todo, now, force \\ false) do
    %{num_rows: n} =
      Repo.query!(
        """
        UPDATE orders SET tax_details = tax_details || jsonb_build_object(
            'tries', coalesce((tax_details->>'tries')::int, 0) + 1,
            'next_try_at', ($3::timestamptz + make_interval(secs => CASE coalesce((tax_details->>'tries')::int, 0)
              WHEN 0 THEN 300 WHEN 1 THEN 900 WHEN 2 THEN 3600 ELSE 86400 END))::text)
        WHERE id = $1 AND tax_details->>'todo' = $2
          AND ($4 OR coalesce((tax_details->>'next_try_at')::timestamptz, '-infinity') <= $3)
        """,
        [Ecto.UUID.dump!(order_id), todo, now, force]
      )

    n == 1
  end

  defp due_ids(todo, now) do
    from(o in Order,
      where: fragment("?->>'todo'", o.tax_details) == ^todo and o.inserted_at > ^NaiveDateTime.add(DateTime.to_naive(now), -@scan_days * 86_400),
      where: fragment("coalesce((?->>'next_try_at')::timestamptz, '-infinity') <= ?", o.tax_details, ^now),
      order_by: o.inserted_at,
      limit: @batch,
      select: o.id
    )
    |> Repo.all()
  end

  # Stripe answered for one order: every other waiting order is asked on the next tick instead
  # of at its backed-off time (one merge; no read-modify-write).
  defp retry_now_all do
    Repo.query!(
      "UPDATE orders SET tax_details = tax_details || jsonb_build_object('next_try_at', now()::text) WHERE tax_details->>'todo' = 'final_tax'"
    )

    :ok
  end

  @doc """
  The admin "Retry Stripe tax now" button: asks Stripe now (skips the wait, still claims the
  order so two clicks or a sweep at the same time make one call). `{:ok, order}` or `{:error, reason}`.
  """
  def retry_now(order_id) do
    with %Order{tax_details: %{"todo" => todo}} when todo in @waiting <- get(order_id),
         true <- claim(order_id, todo, DateTime.utc_now(), true) || {:error, :busy} do
      retried(order_id)
    else
      {:error, _} = error -> error
      _ -> {:error, :not_waiting}
    end
  end

  defp retried(order_id) do
    case Picking.retry_tax(order_id) do
      {:ok, order} ->
        retry_now_all()
        {:ok, order}

      error ->
        error
    end
  end

  ## Recording (Step 5)

  @doc """
  After a capture: records the order's final calculation as a Stripe tax transaction (reference:
  the order number). Mock orders and orders without a final calculation never record. While
  paused, or on a Stripe error, the order keeps `todo = "record"` and the tax tick retries with
  the same idempotency key. A calculation past `expires_at` can't be recorded anymore:
  `todo = "record_failed"` and an alert.
  """
  def record(order_id) do
    case get(order_id) do
      %Order{payment_status: "captured", tax_details: %{"final_calculation_id" => calc} = d} = order
      when is_binary(calc) and not is_map_key(d, "transaction_id") ->
        if d["source"] == "mock", do: :ok, else: do_record(order, calc)

      _ ->
        :ok
    end
  end

  defp do_record(order, calc) do
    cond do
      expired?(order.tax_details["expires_at"]) ->
        Logger.error("[tax] order #{order.order_number}: Stripe's calculation expired before it was recorded; record it in the Stripe Dashboard")
        put_details(order.id, %{"todo" => "record_failed", "failed_reason" => "expired"})

      paused?() ->
        put_details(order.id, %{"todo" => "record"})

      true ->
        case Payments.adapter().record_tax(calc, order.order_number, "taxtx:#{order.id}") do
          {:ok, %{id: tx}} when is_binary(tx) ->
            Picking.mutate(order.id, :tax_recorded, fn o ->
              d = o.tax_details || %{}
              todo = if d["reversal_due"], do: %{"todo" => "reverse"}, else: %{}

              details =
                d
                |> Map.drop(["todo", "reversal_due", "tries", "next_try_at"])
                |> Map.merge(%{"transaction_id" => tx, "transaction_total_cents" => transaction_total(o)})
                |> Map.merge(todo)

              {:ok, %{tax_details: details}}
            end, notify: false)

            :ok

          {:error, reason} ->
            Logger.warning("[tax] order #{order.order_number}: couldn't record the tax transaction (#{inspect(reason)}); retrying")
            put_details(order.id, %{"todo" => "record"})
        end
    end
  end

  defp expired?(at) when is_integer(at), do: at <= System.os_time(:second)
  defp expired?(_at), do: false

  # What the recorded calculation covers (lines, fees and their tax, never the tip): the most
  # reversals can take back. Day 5 records the checkout calculation, so it's the checkout basket.
  defp transaction_total(%Order{tax_details: %{"charged_with" => "checkout_tax"} = d} = o),
    do: (d["subtotal_cents"] || 0) + Payments.cents(o.delivery_fee || 0) + Payments.cents(o.service_fee || 0) + (d["tax_cents"] || 0)

  defp transaction_total(o), do: Payments.cents(o.total_amount || 0) - Payments.cents(o.tip || 0)

  ## Refund reversals

  @doc """
  `charge.refunded` (the webhook): the tax goes back once the transaction exists. Before that the
  order is marked `reversal_due`, and recording hands it over (`todo = "reverse"`). Both writes
  take the order's row lock, so neither can be lost.
  """
  def refunded(%Order{} = order) do
    Picking.mutate(order.id, :tax_refund, fn o ->
      d = o.tax_details

      cond do
        is_nil(d) or d["source"] == "mock" -> :noop
        d["transaction_id"] -> {:ok, %{tax_details: d |> Map.drop(["tries", "next_try_at"]) |> Map.put("todo", "reverse")}}
        true -> {:ok, %{tax_details: Map.put(d, "reversal_due", true)}}
      end
    end, notify: false)

    :ok
  end

  @doc """
  Records a reversal for each new refund (Stripe's list of the intent's refunds). Rules:

    * the tip comes back last: the transaction never had it, so a refund counts against
      items, fees and tax first (`captured − tip`), and only then against the tip;
    * a refund marked `udo_tip_only = "true"` reverses nothing;
    * once the charge is fully refunded, all that's left of the transaction is reversed;
    * never more than what's left; always `mode=partial` (a `full` reversal after partial ones
      would reverse twice); at most #{@max_reversals}.
  """
  def reverse(order_id) do
    with %Order{tax_details: %{"transaction_id" => tx} = d} = order <- get(order_id),
         true <- d["source"] != "mock",
         {:ok, refunds} <- Payments.adapter().list_refunds(order.payment_intent_id) do
      apply_refunds(order, tx, refunds)
    else
      {:error, reason} ->
        Logger.warning("[tax] couldn't list refunds: #{inspect(reason)}; retrying")
        :ok

      _ ->
        :ok
    end
  end

  defp apply_refunds(order, tx, refunds) do
    d = order.tax_details
    captured = Payments.capture_cents(order)
    non_tip = max(captured - Payments.cents(order.tip || 0), 0)
    total = d["transaction_total_cents"] || 0
    done = d["reversed_refunds"] || []

    {_, steps} =
      refunds
      |> Enum.filter(&(&1.status == "succeeded"))
      |> Enum.sort_by(&{&1.created, &1.id})
      |> Enum.reduce({0, []}, fn r, {before, acc} -> {before + r.amount, acc ++ [{r, before, before + r.amount}]} end)

    result =
      Enum.reduce_while(steps, {d["reversed_cents"] || 0, d["reversal_count"] || 0}, fn {r, before, upto}, {reversed, count} ->
        cond do
          r.id in done ->
            {:cont, {reversed, count}}

          true ->
            taxable =
              cond do
                r.metadata["udo_tip_only"] == "true" -> 0
                upto >= captured -> total - reversed
                true -> min(upto, non_tip) - min(before, non_tip)
              end

            amount = taxable |> min(total - reversed) |> max(0)

            case reverse_one(order, tx, r, amount, count) do
              :ok ->
                save_reversal(order.id, r.id, amount, amount > 0)
                {:cont, {reversed + amount, count + if(amount > 0, do: 1, else: 0)}}

              {:error, :limit} ->
                {:halt, :limit}

              {:error, _reason} ->
                {:halt, :retry}
            end
        end
      end)

    pending? = Enum.any?(refunds, &(&1.status == "pending"))

    case result do
      :limit ->
        Logger.error("[tax] order #{order.order_number}: more than #{@max_reversals} refunds; reverse the rest in the Stripe Dashboard")
        put_details(order.id, %{"todo" => "reverse_failed", "failed_reason" => "too_many_reversals"})

      :retry ->
        :ok

      {_reversed, _count} ->
        if pending?, do: :ok, else: clear_todo(order.id, "reverse")
    end
  end

  defp reverse_one(_order, _tx, _refund, 0, _count), do: :ok
  defp reverse_one(_order, _tx, _refund, _amount, count) when count >= @max_reversals, do: {:error, :limit}

  defp reverse_one(order, tx, refund, amount, _count) do
    reference = "#{order.order_number}-refund-#{refund.id}"

    case Payments.adapter().reverse_tax(tx, reference, amount, reference) do
      {:ok, _} ->
        :ok

      # The same refund recorded before (past Stripe's 24-hour idempotency window).
      {:error, {:stripe, _code, message}} when is_binary(message) ->
        if message =~ ~r/reference/i and message =~ ~r/already|exists|unique/i,
          do: :ok,
          else: log_reverse_error(order, message)

      {:error, reason} ->
        log_reverse_error(order, inspect(reason))
    end
  end

  defp log_reverse_error(order, reason) do
    Logger.warning("[tax] order #{order.order_number}: couldn't record a tax reversal (#{reason}); retrying")
    {:error, :stripe}
  end

  defp save_reversal(order_id, refund_id, amount, counted?) do
    Picking.mutate(order_id, :tax_refund, fn o ->
      d = o.tax_details || %{}

      if refund_id in (d["reversed_refunds"] || []) do
        :noop
      else
        {:ok,
         %{tax_details:
             Map.merge(d, %{
               "reversed_refunds" => (d["reversed_refunds"] || []) ++ [refund_id],
               "reversed_cents" => (d["reversed_cents"] || 0) + amount,
               "reversal_count" => (d["reversal_count"] || 0) + if(counted?, do: 1, else: 0)
             })}}
      end
    end, notify: false)
  end

  ## Day 5

  @doc """
  Orders still waiting 5 days into their card hold (holds last #{@hold_days}): charged the picked
  basket with the tax Stripe gave at checkout (what the customer saw), capped at the hold, and
  that checkout calculation is recorded. Marked `charged_with: "checkout_tax"` for review. Orders
  placed before Stripe Tax have no checkout calculation and are never charged this way (their
  alert keeps going). Runs while paused; "Also stop day-5 charges" stops it.
  """
  def charge_day5(now \\ DateTime.utc_now()) do
    if day5_stopped?() do
      0
    else
      cutoff = now |> DateTime.add(-@day5_s, :second) |> DateTime.to_naive()

      waiting_query()
      |> where([o], o.inserted_at <= ^cutoff and o.payment_status == "authorized")
      |> where([o], fragment("?->>'source' = 'stripe' AND (?->>'calculation_id') IS NOT NULL", o.tax_details, o.tax_details))
      |> limit(@batch)
      |> select([o], o.id)
      |> Repo.all()
      |> Enum.count(&match?({:ok, %Order{tax_details: %{"charged_with" => "checkout_tax"}}}, Picking.charge_with_checkout_tax(&1, now)))
    end
  end

  def review_query do
    from o in Order, where: fragment("coalesce((?->>'review_due')::boolean, false)", o.tax_details) and o.status != "cancelled"
  end

  @doc "\"Mark reviewed\" on a day-5 order (admin id and time go on the order's own audit list)."
  def mark_reviewed(order_id, admin) do
    Picking.mutate(order_id, :tax_reviewed, fn o ->
      d = o.tax_details || %{}

      if d["review_due"] do
        entry = %{"type" => "tax_reviewed", "at" => DateTime.utc_now() |> DateTime.to_iso8601(), "by" => to_string(admin.id)}
        {:ok, %{tax_details: Map.delete(d, "review_due"), final_adjustments: (o.final_adjustments || []) ++ [entry]}}
      else
        :noop
      end
    end, notify: false)
  end

  @review_id "tax_review"

  # A push a day while any day-5 order isn't reviewed.
  defp check_review(now) do
    case Repo.aggregate(review_query(), :count) do
      0 ->
        Repo.query!("DELETE FROM metadata WHERE id = $1", [@review_id])

      count ->
        %{num_rows: due} =
          Repo.query!(
            """
            INSERT INTO metadata (id, type, data, inserted_at, updated_at)
            VALUES ($1, 'tax_incident', jsonb_build_object('last_push_at', $2::text), now(), now())
            ON CONFLICT (id) DO UPDATE SET data = metadata.data || jsonb_build_object('last_push_at', $2::text), updated_at = now()
              WHERE (metadata.data->>'last_push_at')::timestamptz <= $3
            """,
            [@review_id, DateTime.to_iso8601(now), DateTime.add(now, -86_400, :second)]
          )

        if due == 1, do: push_admins("Orders to review", "#{count} order(s) were charged with the checkout tax. Check them on /a/orders.")
    end

    :ok
  end

  ## Admin tax address

  @states ~w(AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY)

  @doc "The address the form starts with: the one the order was taxed at, else its delivery address."
  def prefill_address(%Order{} = order) do
    saved = (order.tax_details || %{})["address"]

    cond do
      is_map(saved) -> Map.new(saved, fn {k, v} -> {to_string(k), v} end)
      address = Udo.Addresses.tax_address(Udo.Orders.full_address(order.delivery_address)) -> Map.new(address, fn {k, v} -> {to_string(k), v} end)
      true -> %{"line1" => get_in(order.delivery_address || %{}, ["street"])}
    end
    |> Map.take(~w(line1 city state postal_code))
  end

  @doc "`{:ok, address}` (Stripe's shape) or `{:error, %{field => message}}`: a real state, a 5- or 9-digit ZIP, street and city filled."
  def validate_address(params) do
    trim = fn key -> params |> Map.get(key, "") |> to_string() |> String.trim() end
    address = %{line1: trim.("line1"), city: trim.("city"), state: String.upcase(trim.("state")), postal_code: trim.("postal_code"), country: "US"}

    errors =
      %{}
      |> then(&if(address.line1 == "", do: Map.put(&1, "line1", "enter the street"), else: &1))
      |> then(&if(address.city == "", do: Map.put(&1, "city", "enter the city"), else: &1))
      |> then(&if(address.state in @states, do: &1, else: Map.put(&1, "state", "a 2-letter US state or DC")))
      |> then(&if(address.postal_code =~ ~r/^\d{5}(-\d{4})?$/, do: &1, else: Map.put(&1, "postal_code", "12345 or 12345-6789")))

    if errors == %{}, do: {:ok, address}, else: {:error, errors}
  end

  @doc """
  "Check tax": one Stripe calculation for the order's picked basket at `params`' address (billed:
  at most #{@admin_check_limit} per order an hour). `{:ok, check}` to show the admin (the address
  Stripe used, its tax and the total) and to pass to `use_address/3`, or `{:error, reason}`.
  """
  def check_address(order_id, params, _admin) do
    with {:ok, address} <- validate_address(params),
         %Order{} = order <- get(order_id) || {:error, :not_found},
         items = order.items_snapshot |> Udo.Picking.Items.normalize_all() |> Udo.Picking.Totals.final_lines(),
         {:ok, tax} <- Udo.Payments.Checkout.final_tax(order, items, address: address, limit: {:admin_check, order.id}) do
      money = tax.tax_cents |> Payments.cents_to_money() |> Udo.Money.new()
      totals = Udo.Picking.Totals.final(order, items, money)
      {:ok, %{address: address, tax: tax, total: totals.total_amount, print: Picking.basket_print(items)}}
    end
  end

  @doc """
  "Use this and charge": the checked calculation becomes the order's final tax (only if the basket
  hasn't changed since the check; no second Stripe call), then it's charged. The old and new
  address go on the order's audit list; the log line has the order number and admin id only.
  """
  def use_address(order_id, check, admin) do
    case Picking.use_tax_address(order_id, check, admin) do
      {:ok, order} ->
        Logger.info("[admin] order #{order.order_number}: tax address changed by admin #{admin.id}")
        {:ok, order}

      error ->
        error
    end
  end

  ## The tax tick (every 5 minutes, `Udo.Picking.Sweeper`)

  @doc "One tax tick: limits cleanup, final-tax retries, records, reversals, day 5, then the alerts."
  def run(now \\ DateTime.utc_now()) do
    cleanup_limits()
    paused = paused?()

    taxed =
      if paused,
        do: 0,
        else: due_ids("final_tax", now) |> Enum.count(&(claim(&1, "final_tax", now) and match?({:ok, _}, retried(&1))))

    recorded = if paused, do: 0, else: due_ids("record", now) |> Enum.count(&(claim(&1, "record", now) and record(&1) == :ok))
    reversed = if paused, do: 0, else: due_ids("reverse", now) |> Enum.count(&(claim(&1, "reverse", now) and reverse(&1) == :ok))
    day5 = charge_day5(now)

    check_incident(now)
    check_pause(now)
    check_review(now)

    %{taxed: taxed, recorded: recorded, reversed: reversed, day5: day5}
  end

  ## Helpers

  defp get(order_id) do
    case Ecto.UUID.cast(order_id) do
      {:ok, id} -> Repo.get(Order, id)
      :error -> nil
    end
  end

  defp put_details(order_id, values) do
    Picking.mutate(order_id, :tax_job, fn o -> {:ok, %{tax_details: Map.merge(o.tax_details || %{}, values)}} end, notify: false)
    :ok
  end

  defp clear_todo(order_id, todo) do
    Picking.mutate(order_id, :tax_job, fn o ->
      d = o.tax_details || %{}
      if d["todo"] == todo, do: {:ok, %{tax_details: Map.drop(d, ["todo", "tries", "next_try_at"])}}, else: :noop
    end, notify: false)

    :ok
  end

end
