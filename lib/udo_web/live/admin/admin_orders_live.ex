defmodule UdoWeb.AdminOrdersLive do
  use UdoWeb, :live_view

  require Logger

  # /a/orders — copy of the SUS-this page (SUS-this/src/routes/admin/orders/+page.svelte).
  # Only calls existing code: Udo.Admin.AdminOrders, Udo.Picking.admin_set_status/4, Udo.Personalize.
  # Worker pay: only Udo.Payments.Payouts (all Stripe logic stays there). No Stripe call on page load.

  alias Udo.Admin.AdminOrders
  alias Udo.Orders.Status
  alias Udo.Payments.Payouts
  import UdoWeb.OrderLive, only: [to_money: 1]

  on_mount {UdoWeb.AdminLive, :require_admin}

  # Same list and labels as the Svelte page.
  @money_actions ~w(approve retry pay_now resolve top_up take_back refund)

  @statuses [
    {"pending", "Pending"},
    {"placed", "Placed"},
    {"confirmed", "Confirmed"},
    {"accepted", "Accepted"},
    {"picking", "Shopping (picking)"},
    {"picked", "Picked"},
    {"in_transit", "On the way"},
    {"completed", "Delivered (completed)"},
    {"cancelled", "Cancelled"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    prefs = Udo.Personalize.get()

    {:ok,
     socket
     |> assign(
       page_title: "Orders · Admin",
       status_filter: "",
       type_filter: "",
       payout_filter: "",
       # "Auto-pay workers" (company-wide, Udo.SiteVariables): OFF = every payout waits for Approve.
       autopay: Udo.SiteVariables.payout_settings().autopay,
       # The money confirm box (approve, refund, top-up, ...) while open: %{action, order, token, ...}.
       money_box: nil,
       # The expanded order's money history (Udo.MoneyEvent rows).
       history: [],
       expanded_id: nil,
       pending_change: nil,
       saving_id: nil,
       select_rev: 0,
       send_text_msg: get_in(prefs, ["adminOrders", "sendTextMsg"]) == true,
       # "Re-send all" confirm box: %{orders: n, drivers: m} while open.
       resend_counts: nil,
       # Tax address form per order: the last "Check tax" answer and the form's errors.
       tax_checks: %{},
       tax_errors: %{},
       # Keeps the red "No driver · N min" tags current (ticks every 30 s).
       now: DateTime.utc_now()
     )
     |> tap(fn socket -> if connected?(socket), do: :timer.send_interval(30_000, :tick) end)
     |> load_orders(), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:tick, socket), do: {:noreply, assign(socket, now: DateTime.utc_now())}

  # Driver pay: once the order finished, the frozen pay that is actually paid (never changes);
  # before that, the same number the driver sees on the offer (pay + tip).
  defp load_orders(socket) do
    rows = Enum.map(AdminOrders.list_orders(), &Map.put(&1, :driver_pay, driver_pay(&1.order)))

    socket
    |> assign(orders: rows, payout_counts: Payouts.open_counts())
    |> load_history()
  end

  defp driver_pay(%{worker_pay_cents: cents}) when is_integer(cents), do: Udo.Payments.cents_to_money(cents)
  defp driver_pay(order), do: Udo.Orders.offer_pay(order).total

  defp load_history(%{assigns: %{expanded_id: nil}} = socket), do: assign(socket, history: [])
  defp load_history(socket), do: assign(socket, history: Payouts.history(socket.assigns.expanded_id))

  @impl true
  def handle_event("refresh", _params, socket), do: {:noreply, load_orders(socket)}

  def handle_event("filter", params, socket) do
    {:noreply,
     assign(socket, status_filter: params["status"] || "", type_filter: params["type"] || "",
       payout_filter: params["payout"] || "")}
  end

  def handle_event("payout_filter", %{"status" => status}, socket),
    do: {:noreply, assign(socket, payout_filter: status)}

  def handle_event("toggle", %{"id" => id}, socket) do
    {:noreply,
     socket
     |> assign(expanded_id: if(socket.assigns.expanded_id == id, do: nil, else: id))
     |> load_history()}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case AdminOrders.delete_order(id) do
      :ok ->
        {:noreply, update(socket, :orders, fn rows -> Enum.reject(rows, &(&1.order.id == id)) end)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to delete order: #{error_text(reason)}")}
    end
  end

  def handle_event("set_status", %{"order_id" => id, "status" => to}, socket) do
    # The select snaps back to the saved status until the server agrees.
    socket = update(socket, :select_rev, &(&1 + 1))
    row = Enum.find(socket.assigns.orders, &(&1.order.id == id))

    cond do
      is_nil(row) or to == row.order.status ->
        {:noreply, socket}

      to in ["cancelled", "completed"] ->
        {:noreply, assign(socket, pending_change: %{row: row, to: to, reason: "", autopay: Udo.SiteVariables.payout_settings().autopay})}

      true ->
        {:noreply, save_status(socket, id, to, nil)}
    end
  end

  def handle_event("reason_change", %{"reason" => reason}, socket) do
    {:noreply, update(socket, :pending_change, &(&1 && %{&1 | reason: reason}))}
  end

  def handle_event("confirm_status", params, socket) do
    case socket.assigns.pending_change do
      nil ->
        {:noreply, socket}

      %{row: row, to: to} = change ->
        reason = String.trim(params["reason"] || change.reason)

        {:noreply,
         socket
         |> assign(pending_change: nil)
         |> save_status(row.order.id, to, if(reason == "", do: nil, else: reason))}
    end
  end

  def handle_event("cancel_confirm", _params, socket),
    do: {:noreply, assign(socket, pending_change: nil)}

  # "Re-send all open orders": first the confirm box with the counts, then the send.
  def handle_event("resend_all_ask", _params, socket),
    do: {:noreply, assign(socket, resend_counts: Udo.Orders.open_offer_counts())}

  def handle_event("resend_all_cancel", _params, socket), do: {:noreply, assign(socket, resend_counts: nil)}

  def handle_event("resend_all", _params, socket) do
    {:ok, count} = Udo.Orders.resend_all_open()

    {:noreply,
     socket
     |> assign(resend_counts: nil)
     |> put_flash(:info, "Re-sent #{count} open order#{if count != 1, do: "s"}.")}
  end

  # Tax buttons. Each one checks the admin role again here, not only when the page opened.

  # Asks Stripe again for a waiting order (the tax tick also does, with backoff).
  def handle_event("retry_tax", %{"id" => id}, socket) do
    admin_only(socket, fn admin ->
      case Udo.Payments.Tax.retry_now(id) do
        {:ok, _order} -> put_flash(socket, :info, "Stripe answered: the order has its tax and is being charged.")
        {:error, reason} -> put_flash(socket, :error, "No final tax yet (#{tax_reason(reason)}). Nothing was charged.")
      end
      |> tap(fn _ -> Logger.info("[admin] retry tax on order #{id} by admin #{admin.id}") end)
    end)
  end

  # "Check tax": one Stripe calculation at the typed address (shown before anything is charged).
  def handle_event("check_tax_address", %{"order_id" => id, "a" => params}, socket) do
    admin_only(socket, fn admin ->
      case Udo.Payments.Tax.check_address(id, params, admin) do
        {:ok, check} ->
          assign(socket, tax_checks: Map.put(socket.assigns.tax_checks, id, Map.put(check, :form, params)),
            tax_errors: Map.delete(socket.assigns.tax_errors, id))

        {:error, %{} = errors} ->
          assign(socket, tax_checks: Map.put(socket.assigns.tax_checks, id, %{form: params}), tax_errors: Map.put(socket.assigns.tax_errors, id, errors))

        {:error, reason} ->
          socket
          |> assign(tax_checks: Map.put(socket.assigns.tax_checks, id, %{form: params}))
          |> put_flash(:error, "Stripe couldn't tax that address (#{tax_reason(reason)}). Nothing was charged.")
      end
    end)
  end

  # "Use this and charge": the checked calculation becomes the final tax, then the card is charged.
  def handle_event("use_tax_address", %{"id" => id}, socket) do
    admin_only(socket, fn admin ->
      case socket.assigns.tax_checks[id] do
        %{tax: _} = check ->
          case Udo.Payments.Tax.use_address(id, check, admin) do
            {:ok, _order} ->
              socket
              |> assign(tax_checks: Map.delete(socket.assigns.tax_checks, id))
              |> put_flash(:info, "Tax address saved. The order has its tax and is being charged.")

            {:error, :basket_changed} ->
              put_flash(socket, :error, "The basket changed since the check. Check tax again.")

            {:error, reason} ->
              put_flash(socket, :error, "Couldn't use it (#{tax_reason(reason)}). Nothing was charged.")
          end

        _ ->
          put_flash(socket, :error, "Check tax first.")
      end
    end)
  end

  def handle_event("mark_tax_reviewed", %{"id" => id}, socket) do
    admin_only(socket, fn admin ->
      case Udo.Payments.Tax.mark_reviewed(id, admin) do
        {:ok, _} -> put_flash(socket, :info, "Marked reviewed.")
        {:error, _} -> put_flash(socket, :error, "Couldn't mark it reviewed. Please try again.")
      end
    end)
  end

  def handle_event("resend_one", %{"id" => id}, socket) do
    case Udo.Orders.resend_open(id) do
      :ok -> {:noreply, put_flash(socket, :info, "Order re-sent to online drivers.")}
      _ -> {:noreply, socket |> put_flash(:error, "That order isn't open anymore.") |> load_orders()}
    end
  end

  # Worker pay. Each button checks the admin role again here, and every money action opens the
  # confirm box first (amount + reason). The box's one-time token makes a second click do nothing.

  def handle_event("toggle_autopay", _params, socket) do
    admin_only(socket, fn admin ->
      on? = !socket.assigns.autopay
      :ok = Payouts.set_autopay(on?, admin)
      Logger.info("[admin] auto-pay workers #{if on?, do: "ON", else: "OFF"} by admin #{admin.id}")

      socket
      |> assign(autopay: on?)
      |> put_flash(:info, if(on?, do: "Auto-pay is ON for new jobs. Orders already on hold still need Approve.",
                            else: "Auto-pay is OFF. New jobs' pay waits for Approve."))
    end)
  end

  # Opens the box. Take back / top up / refund ask Stripe once here (never on page load) for
  # the most that can be sent.
  def handle_event("money_ask", %{"action" => action, "id" => id}, socket) when action in @money_actions do
    admin_only(socket, fn _admin ->
      case Enum.find(socket.assigns.orders, &(&1.order.id == id)) do
        nil -> socket
        row -> open_money_box(socket, action, row)
      end
    end)
  end

  def handle_event("money_cancel", _params, socket), do: {:noreply, assign(socket, money_box: nil)}

  def handle_event("money_confirm", params, socket) do
    admin_only(socket, fn admin ->
      case socket.assigns.money_box do
        nil -> socket
        box -> socket |> assign(money_box: nil) |> money_result(box, run_money(box, params, admin))
      end
    end)
  end

  def handle_event("check_stripe", %{"id" => event_id}, socket) do
    admin_only(socket, fn admin ->
      Logger.info("[admin] check Stripe for money event #{event_id} by admin #{admin.id}")

      case Payouts.check_stripe(event_id) do
        {:ok, "ok"} -> put_flash(socket, :info, "Found it in Stripe: it went through.")
        {:ok, "not_sent"} -> put_flash(socket, :info, "Not in Stripe: it was never sent. You can try again.")
        {:error, :too_soon} -> put_flash(socket, :error, "Still too new to tell. Check again in a few minutes.")
        {:error, reason} -> put_flash(socket, :error, "Couldn't check Stripe (#{reason_text(reason)}).")
      end
    end)
  end

  def handle_event("toggle_send_text", _params, socket) do
    value = !socket.assigns.send_text_msg

    case Udo.Personalize.update(%{"adminOrders" => %{"sendTextMsg" => value}}) do
      {:ok, _} ->
        {:noreply, assign(socket, send_text_msg: value)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to save the send text msg setting.")}
    end
  end

  defp open_money_box(socket, action, row) do
    o = row.order
    box = %{action: action, order: o, worker: worker_name(row), token: Ecto.UUID.generate(), max_cents: nil, note: nil}

    limit =
      case action do
        "take_back" -> Payouts.worker_balance(o.shopper_id)
        "top_up" -> Payouts.platform_balance()
        "refund" -> Payouts.refundable_cents(o)
        _ -> nil
      end

    case limit do
      nil -> assign(socket, money_box: box)
      {:ok, cents} -> assign(socket, money_box: %{box | max_cents: cents, note: limit_note(action, cents)})
      {:error, reason} -> put_flash(socket, :error, "Couldn't ask Stripe (#{reason_text(reason)}). Nothing was sent.")
    end
  end

  defp limit_note("take_back", cents), do: "Worker has $#{Udo.Payments.cents_to_money(cents)} in Stripe."
  defp limit_note("top_up", cents), do: "U-DO's Stripe balance: $#{Udo.Payments.cents_to_money(cents)} available."
  defp limit_note("refund", cents), do: "Left to refund: $#{Udo.Payments.cents_to_money(cents)}."

  defp run_money(%{action: action, order: o, token: token}, params, admin) do
    reason = params["reason"] || ""

    with {:ok, cents} <- money_cents(action, params["amount"]) do
      case action do
        "approve" -> Payouts.approve(o.id, admin, reason, token)
        "retry" -> Payouts.retry_now(o.id, admin, reason, token)
        "pay_now" -> Payouts.pay_now(o.id, admin, reason, token)
        "resolve" -> Payouts.resolve(o.id, admin, reason, token)
        "top_up" -> Payouts.top_up(o.id, cents, admin, reason, token)
        "take_back" -> Payouts.take_back(o.id, cents, admin, reason, token)
        "refund" -> Payouts.refund_customer(o.id, cents, admin, reason, token)
      end
    end
  end

  defp money_cents(action, raw) when action in ["top_up", "take_back", "refund"] do
    case raw |> to_string() |> String.trim() |> String.replace("$", "") |> Decimal.parse() do
      {d, ""} -> if Decimal.gt?(d, 0), do: {:ok, Udo.Payments.cents(d)}, else: {:error, :bad_amount}
      _ -> {:error, :bad_amount}
    end
  end

  defp money_cents(_action, _raw), do: {:ok, nil}

  defp money_result(socket, box, {:ok, _}), do: put_flash(socket, :info, money_done(box.action))
  defp money_result(socket, _box, {:error, reason}), do: put_flash(socket, :error, money_error(reason))

  defp money_done("approve"), do: "Approved. The worker is being paid."
  defp money_done("retry"), do: "Retried. See the payout state."
  defp money_done("pay_now"), do: "Sent to Stripe. See the payout state."
  defp money_done("resolve"), do: "Marked resolved."
  defp money_done("top_up"), do: "Top-up sent to the worker."
  defp money_done("take_back"), do: "Taken back from the worker."
  defp money_done("refund"), do: "Refund sent. The customer gets it in 5–10 days."

  defp money_error({:low_balance, cents}), do: "U-DO's Stripe balance is only $#{Udo.Payments.cents_to_money(cents)}. Add money in Stripe first. Nothing was sent."

  defp money_error({:low_worker_balance, cents}),
    do: "Worker has $#{Udo.Payments.cents_to_money(cents)} in Stripe. You can take back at most that. The rest was already sent to their bank."

  defp money_error({:take_back_failed, _code}), do: "Take-back failed: the worker's Stripe balance is too low. Nothing was taken."
  defp money_error({:over_charge, cents}), do: "You can refund at most $#{Udo.Payments.cents_to_money(cents)}."
  defp money_error(:duplicate), do: "Already done (this box was used). Nothing more was sent."
  defp money_error(:reason_required), do: "Type a reason first."
  defp money_error(:bad_amount), do: "Type an amount above $0."
  defp money_error({:not_in, status}), do: "The payout is #{payout_label(status) || "not set"} now. Nothing was done."
  defp money_error(reason), do: "Couldn't do it (#{reason_text(reason)}). Nothing was sent."

  defp reason_text(:no_account), do: "the worker hasn't set up payouts"
  defp reason_text(:not_paid), do: "the worker wasn't paid yet"
  defp reason_text(:not_charged), do: "the card wasn't charged"
  defp reason_text(:not_found), do: "not found"
  defp reason_text(:already_checked), do: "already checked"
  defp reason_text({:network, _}), do: "Stripe didn't answer"
  defp reason_text({:stripe, code, _}), do: "Stripe: #{code}"
  defp reason_text(reason), do: inspect(reason)

  defp admin_only(socket, fun) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin),
      do: {:noreply, socket |> fun.(admin) |> load_orders()},
      else: {:noreply, put_flash(socket, :error, "Admins only.")}
  end

  defp tax_reason(:tax_unavailable), do: "Stripe Tax isn't answering"
  defp tax_reason(:bad_address), do: "Stripe can't place the address"
  defp tax_reason(:no_address), do: "no address with a state and ZIP"
  defp tax_reason(:paused), do: "checkout is paused"
  defp tax_reason(:too_many_tax_checks), do: "3 checks an hour for one order: wait a few minutes before checking again"
  defp tax_reason(:basket_changed), do: "the basket changed meanwhile"
  defp tax_reason(:not_waiting), do: "the order isn't waiting for tax"
  defp tax_reason(:busy), do: "another retry is running"
  defp tax_reason(reason), do: to_string(reason)

  defp save_status(socket, id, to, reason) do
    admin = socket.assigns.current_user

    case Udo.Picking.admin_set_status(id, to, admin, notify: true, reason: reason) do
      {:ok, order} ->
        update(socket, :orders, fn rows ->
          Enum.map(rows, fn
            %{order: %{id: ^id} = o} = row ->
              %{row | order: %{o | status: order.status, payment_status: order.payment_status, payout_status: order.payout_status,
                                   worker_pay_cents: order.worker_pay_cents, payout_details: order.payout_details}}

            row ->
              row
          end)
        end)

      {:error, reason} ->
        put_flash(socket, :error, "Failed to change status: #{error_text(reason)}")
    end
    |> assign(payout_counts: Payouts.open_counts())
  end

  defp error_text(:not_found), do: "Order not found"
  defp error_text(:use_admin_cancel), do: "Order is in progress; cancel it before deleting"
  defp error_text(:has_money_records), do: "This order has money records. It can't be deleted."

  defp error_text(:not_charged_yet),
    do: "The card isn't charged yet (Stripe tax pending or the charge failed). Get it charged first, then cancel."

  defp error_text(:needs_shopper),
    do: "No shopper on this order; a shopper must claim it in the app first"

  defp error_text(:unknown_status), do: "Unknown status"
  defp error_text({:invalid_move, from, to}), do: "Can't move an order from #{from} to #{to}"
  defp error_text(:over_authorization), do: "Final total is more than the card hold"
  defp error_text(reason) when is_binary(reason), do: reason
  defp error_text(reason), do: inspect(reason)

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    filtered =
      Enum.filter(assigns.orders, fn r ->
        (assigns.status_filter == "" or r.order.status == assigns.status_filter or
           (assigns.status_filter == "no_photo" and no_photo?(r.order))) and
          (assigns.type_filter == "" or r.brand_type == assigns.type_filter) and
          (assigns.payout_filter == "" or r.order.payout_status == assigns.payout_filter)
      end)

    assigns =
      assign(assigns,
        filtered: filtered,
        statuses: @statuses,
        status_options: assigns.orders |> Enum.map(& &1.order.status) |> Enum.uniq(),
        type_options: assigns.orders |> Enum.map(& &1.brand_type) |> Enum.uniq()
      )

    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex flex-wrap items-center justify-between gap-3 mb-6">
        <div class="flex items-center gap-4">
          <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
            </svg>
          </.link>
          <div>
            <h1 class="text-xl font-bold text-gray-900">Brand Orders</h1>
            <p class="text-sm text-gray-500">All grocery, restaurant & pharmacy brand orders</p>
          </div>
        </div>
        <div class="flex items-center gap-4">
          <label
            class="flex items-center gap-2 text-sm text-gray-600 cursor-pointer select-none"
            title="ON: a delivered job with a photo pays the worker automatically. OFF: every payout waits for Approve."
          >
            <span>Auto-pay workers</span>
            <button
              type="button"
              role="switch"
              aria-checked={to_string(@autopay)}
              aria-label="Auto-pay workers"
              phx-click="toggle_autopay"
              data-confirm={
                if @autopay,
                  do: "Turn auto-pay OFF? New jobs' pay will wait for Approve.",
                  else: "Turn auto-pay ON? New delivered jobs with a photo pay the worker automatically. Orders already on hold still need Approve."
              }
              class={[
                "relative inline-flex items-center h-5 w-9 rounded-full transition-colors cursor-pointer",
                if(@autopay, do: "bg-orange-500", else: "bg-gray-300")
              ]}
            >
              <span class={[
                "inline-block w-3.5 h-3.5 transform bg-white rounded-full transition-transform",
                if(@autopay, do: "translate-x-4.5", else: "translate-x-0.5")
              ]}>
              </span>
            </button>
          </label>
          <label
            class="flex items-center gap-2 text-sm text-gray-600 cursor-pointer select-none"
            title="Text all drivers when a new order arrives"
          >
            <span>Send text msg</span>
            <button
              type="button"
              role="switch"
              aria-checked={to_string(@send_text_msg)}
              aria-label="Send text msg"
              phx-click="toggle_send_text"
              class={[
                "relative inline-flex items-center h-5 w-9 rounded-full transition-colors cursor-pointer",
                if(@send_text_msg, do: "bg-orange-500", else: "bg-gray-300")
              ]}
            >
              <span class={[
                "inline-block w-3.5 h-3.5 transform bg-white rounded-full transition-transform",
                if(@send_text_msg, do: "translate-x-4.5", else: "translate-x-0.5")
              ]}>
              </span>
            </button>
          </label>
          <button
            phx-click="resend_all_ask"
            class="text-sm text-white bg-orange-500 hover:bg-orange-600 font-semibold rounded-lg px-3 py-1.5"
            title="Send every open order to online drivers again (clears their ✕ declines)"
          >
            Re-send all open orders
          </button>
          <button
            phx-click="refresh"
            class="text-sm text-orange-600 hover:text-orange-700 font-medium flex items-center gap-1"
          >
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
              />
            </svg>
            Refresh
          </button>
        </div>
      </div>

      <div :if={@payout_counts != %{}} id="payout-counts" class="mb-3 text-sm">
        <button
          :for={{status, label} <- [{"on_hold", "on hold"}, {"needs_review", "needs review"}]}
          :if={@payout_counts[status]}
          type="button"
          phx-click="payout_filter"
          phx-value-status={status}
          class="mr-3 font-semibold text-orange-700 hover:underline"
        >
          {@payout_counts[status]} {label}
        </button>
      </div>

      <form phx-change="filter" class="flex flex-wrap gap-3 mb-6">
        <select
          name="status"
          class="border border-gray-200 rounded-lg px-3 py-2 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-orange-400"
        >
          <option value="">All Statuses</option>
          <option value="no_photo" selected={@status_filter == "no_photo"}>
            No photo
          </option>
          <option :for={s <- @status_options} value={s} selected={s == @status_filter}>
            {String.replace(s || "", "_", " ")}
          </option>
        </select>
        <select
          name="type"
          class="border border-gray-200 rounded-lg px-3 py-2 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-orange-400"
        >
          <option value="">All Types</option>
          <option :for={t <- @type_options} value={t} selected={t == @type_filter}>{t}</option>
        </select>
        <select
          name="payout"
          aria-label="Payout"
          class="border border-gray-200 rounded-lg px-3 py-2 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-orange-400"
        >
          <option value="">Payout: All</option>
          <option
            :for={{v, label} <- [{"on_hold", "On hold"}, {"needs_review", "Needs review"}, {"failed", "Failed"}, {"waiting_for_account", "Waiting for bank"}, {"paid", "Paid"}]}
            value={v}
            selected={v == @payout_filter}
          >
            {label}
          </option>
        </select>
        <span class="text-sm text-gray-400 self-center ml-auto">
          {length(@filtered)} order{if length(@filtered) != 1, do: "s"}
        </span>
      </form>

      <div :if={@filtered == []} class="text-center py-20 text-gray-400">
        <p class="text-lg font-medium">No orders found</p>
        <p class="text-sm mt-1">Try adjusting your filters.</p>
      </div>

      <div class="space-y-3">
        <.order_row
          :for={row <- @filtered}
          row={row}
          expanded={@expanded_id == row.order.id}
          saving={@saving_id == row.order.id}
          statuses={@statuses}
          select_rev={@select_rev}
          now={@now}
          tax_check={@tax_checks[row.order.id]}
          tax_errors={@tax_errors[row.order.id] || %{}}
          history={if @expanded_id == row.order.id, do: @history, else: []}
        />
      </div>

      <.confirm_box :if={@pending_change} change={@pending_change} />
      <.money_box :if={@money_box} box={@money_box} />
      <.resend_box :if={@resend_counts} counts={@resend_counts} />

      <footer class="text-center text-xs text-gray-400 py-6 mt-6 border-t border-gray-100">
        {Udo.SiteVariables.company_name()} Admin · Brand Orders
      </footer>
    </div>
    """
  end

  attr :o, :map, required: true
  attr :check, :map, default: nil
  attr :errors, :map, default: %{}

  # The order's tax job (Udo.Payments.Tax): waiting (with its reason, the hold's days left, a
  # retry and the tax address form), the day-5 review, or a record/reversal that needs a person.
  defp tax_box(assigns) do
    d = assigns.o.tax_details || %{}
    waiting? = Udo.Picking.tax_pending?(assigns.o)
    form = if waiting?, do: (assigns.check && assigns.check[:form]) || Udo.Payments.Tax.prefill_address(assigns.o), else: %{}
    assigns = assign(assigns, d: d, form: form, days: if(waiting?, do: Udo.Payments.Tax.hold_days_left(assigns.o)))

    ~H"""
    <div :if={Udo.Picking.tax_pending?(@o)} id={"tax-pending-#{@o.id}"} class="my-1 rounded bg-red-50 p-2 text-xs text-red-700">
      <p :if={@d["todo"] == "fix_address"}>
        Tax pending: Stripe can't tax this address ({@d["pending_reason"]}). Fix the tax address below. Nothing is charged until then.
      </p>
      <p :if={@d["todo"] != "fix_address"}>
        Tax pending: no final Stripe tax ({@d["pending_reason"]}). Nothing is charged until Stripe answers.
      </p>
      <p class="font-semibold">Card hold: {@days} day(s) left.</p>
      <button type="button" phx-click="retry_tax" phx-value-id={@o.id}
        class="mt-1 block rounded bg-red-600 px-2 py-1 font-semibold text-white hover:bg-red-700">
        Retry Stripe tax now
      </button>

      <form id={"tax-address-#{@o.id}"} phx-submit="check_tax_address" class="mt-2 grid grid-cols-2 gap-1">
        <input type="hidden" name="order_id" value={@o.id} />
        <label :for={{key, label} <- [{"line1", "Street"}, {"city", "City"}, {"state", "State"}, {"postal_code", "ZIP"}]} class="block">
          {label}
          <input type="text" name={"a[#{key}]"} value={@form[key]}
            class={["w-full rounded border bg-white px-1 py-0.5 text-gray-900", @errors[key] && "border-red-500"]} />
          <span :if={@errors[key]} class="block text-red-600">{@errors[key]}</span>
        </label>
        <button type="submit" class="col-span-2 rounded bg-gray-800 px-2 py-1 font-semibold text-white hover:bg-gray-900">
          Check tax
        </button>
      </form>

      <div :if={@check && @check[:tax]} id={"tax-check-#{@o.id}"} class="mt-2 rounded bg-white p-2 text-gray-800">
        <p>Stripe taxed: {@check.address.line1}, {@check.address.city}, {@check.address.state} {@check.address.postal_code}</p>
        <p>Tax ${Udo.Payments.cents_to_money(@check.tax.tax_cents)} · Total ${to_money(@check.total)}</p>
        <button type="button" phx-click="use_tax_address" phx-value-id={@o.id}
          data-confirm="Charge this order with this tax?"
          class="mt-1 rounded bg-red-600 px-2 py-1 font-semibold text-white hover:bg-red-700">
          Use this and charge
        </button>
      </div>
    </div>

    <div :if={@d["review_due"]} id={"tax-review-#{@o.id}"} class="my-1 rounded bg-amber-50 p-2 text-xs text-amber-800">
      Charged with the checkout tax on day 5 of the card hold (Stripe had no final answer). Check the tax
      transaction in the Stripe Dashboard.
      <button type="button" phx-click="mark_tax_reviewed" phx-value-id={@o.id}
        class="mt-1 block rounded bg-amber-600 px-2 py-1 font-semibold text-white hover:bg-amber-700">
        Mark reviewed
      </button>
    </div>

    <div :if={@d["todo"] in ["record_failed", "reverse_failed"]} id={"tax-failed-#{@o.id}"} class="my-1 rounded bg-red-50 p-2 text-xs text-red-700">
      Tax not {if @d["todo"] == "record_failed", do: "recorded", else: "reversed"} with Stripe ({@d["failed_reason"]}). Fix it in the Stripe Dashboard.
    </div>
    """
  end

  attr :row, :map, required: true
  attr :expanded, :boolean, default: false
  attr :saving, :boolean, default: false
  attr :statuses, :list, required: true
  attr :select_rev, :integer, default: 0
  attr :now, :any, required: true
  attr :tax_check, :map, default: nil
  attr :tax_errors, :map, default: %{}
  attr :history, :list, default: []

  defp order_row(assigns) do
    o = assigns.row.order

    assigns =
      assign(assigns,
        o: o,
        no_driver: Udo.Orders.no_driver_minutes(o, assigns.now),
        open?: Udo.Orders.open_order?(o),
        items: o.items_snapshot || [],
        addr: o.delivery_address || %{},
        customer: customer_name(assigns.row)
      )

    ~H"""
    <div class={[
      "bg-white border rounded-xl p-4 transition",
      if(@expanded, do: "border-orange-500 shadow-md", else: "border-gray-200 hover:border-orange-300")
    ]}>
      <div class="flex items-start justify-between gap-3">
        <div
          phx-click="toggle"
          phx-value-id={@o.id}
          class="flex items-start gap-3 min-w-0 flex-1 cursor-pointer"
        >
          <img
            :if={brand_logo(@row)}
            src={brand_logo(@row)}
            alt={@o.brand_name}
            class="w-10 h-10 rounded-full object-cover bg-gray-100 flex-shrink-0"
          />
          <div
            :if={!brand_logo(@row)}
            class="w-10 h-10 rounded-full bg-gray-100 flex items-center justify-center flex-shrink-0 text-lg"
          >
            {type_icon(@row.brand_type)}
          </div>
          <div class="min-w-0">
            <div class="flex items-center gap-2 flex-wrap">
              <h3 class="font-semibold text-gray-900 text-sm">{@o.brand_name || "Unknown Brand"}</h3>
              <span class="text-xs text-gray-400">{type_icon(@row.brand_type)} {@row.brand_type}</span>
              <span
                :if={no_photo?(@o)}
                class="text-[10px] font-semibold px-2 py-0.5 rounded-full bg-red-100 text-red-700"
              >
                No photo
              </span>
              <span
                :if={payout_label(@o.payout_status)}
                class={["text-[10px] font-semibold px-2 py-0.5 rounded-full", payout_color(@o.payout_status)]}
              >
                {payout_label(@o.payout_status)}
              </span>
              <span
                :if={@no_driver}
                class="text-[10px] font-bold px-2 py-0.5 rounded-full bg-red-600 text-white"
              >
                No driver · {@no_driver} min
              </span>
            </div>
            <div class="flex flex-wrap items-center gap-3 mt-1 text-xs text-gray-500">
              <span>#{@o.order_number || String.slice(@o.id, -8, 8)}</span>
              <span :if={@customer}>👤 {@customer}</span>
              <span>{length(@items)} item{if length(@items) != 1, do: "s"}</span>
              <span>
                ${to_money(@o.total_amount)}
                <span class="text-black">| Driver pay = ${to_money(@row.driver_pay)}</span>
              </span>
            </div>
            <div class="mt-1 text-xs text-gray-400">{format_time(@o.inserted_at)}</div>
          </div>
        </div>

        <div class="flex items-center gap-2 flex-shrink-0">
          <button
            :if={@open?}
            phx-click="resend_one"
            phx-value-id={@o.id}
            title="Send this order to online drivers again (clears their ✕ declines)"
            class="text-[11px] font-semibold text-orange-600 hover:bg-orange-50 rounded-full px-2.5 py-1 border border-orange-200"
          >
            Re-send
          </button>
          <button
            :if={!AdminOrders.money_records?(@o)}
            phx-click="delete"
            phx-value-id={@o.id}
            data-confirm={"Delete order #{@o.id}? This will remove it permanently."}
            aria-label="Delete order"
            title="Delete order"
            class="w-7 h-7 rounded-full flex items-center justify-center text-red-500 hover:bg-red-50 hover:text-red-600 transition"
          >
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16"
              />
            </svg>
          </button>
          <form phx-change="set_status" id={"status-form-#{@o.id}-#{@select_rev}"}>
            <input type="hidden" name="order_id" value={@o.id} />
            <select
              name="status"
              aria-label="Order status"
              title="Change order status"
              disabled={@saving}
              class={[
                "text-[10px] font-bold uppercase pl-2.5 pr-6 py-1 rounded-full border-0 cursor-pointer disabled:cursor-not-allowed focus:outline-none focus:ring-2 focus:ring-orange-400",
                status_color(@o.status)
              ]}
            >
              <option :if={!Enum.any?(@statuses, fn {v, _} -> v == @o.status end)} value={@o.status} selected>
                {@o.status || "unknown"}
              </option>
              <option
                :for={{value, label} <- @statuses}
                value={value}
                selected={value == @o.status}
                disabled={!Status.advance?(@o.status, value)}
              >
                {label}
              </option>
            </select>
          </form>
          <svg
            phx-click="toggle"
            phx-value-id={@o.id}
            class={["w-4 h-4 text-gray-400 transition-transform cursor-pointer", @expanded && "rotate-180"]}
            fill="none"
            stroke="currentColor"
            viewBox="0 0 24 24"
          >
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
          </svg>
        </div>
      </div>

      <div :if={@expanded} class="border-t border-gray-100 mt-3 pt-3 space-y-4">
        <.section title="Customer">
          <.info label="Name" value={@customer} />
          <.info label="Phone" value={@row.customer_phone} />
          <.info label="Email" value={@row.customer_email} />
          <.info label="Address" value={address_line(@addr)} />
          <.info label="ID" value={@o.user_id} />
        </.section>

        <.section title="Store">
          <.info label="Name" value={@o.brand_name} />
          <.info label="Address" value={nil} />
          <.info label="Type" value={@row.brand_type} />
        </.section>

        <.section :if={@addr["street"]} title="Delivery">
          <.info label="Address" value={@addr["street"]} />
          <.info label="City" value={@addr["city"]} />
          <.info label="State" value={@addr["state"]} />
          <.info label="Zip" value={@addr["zip"]} />
          <.info :if={@o.delivery_notes} label="Instructions" value={@o.delivery_notes} />
        </.section>

        <.section
          :if={@o.delivery_photo_url || @o.delivery_proof_note || @o.delivery_no_photo_reason}
          title="Proof of delivery"
        >
          <a :if={@o.delivery_photo_url} href={Udo.Upload.UploadImage.signed_photo_url(@o.delivery_photo_url)} target="_blank" rel="noopener">
            <img
              src={Udo.Upload.UploadImage.signed_photo_url(@o.delivery_photo_url)}
              alt="Delivery photo"
              class="w-48 max-h-48 object-cover rounded-lg border border-gray-200 my-1"
            />
          </a>
          <.info :if={@o.delivery_proof_note} label="Driver note" value={@o.delivery_proof_note} />
          <.info
            :if={@o.delivery_no_photo_reason}
            label="No photo, reason"
            value={@o.delivery_no_photo_reason}
          />
        </.section>

        <div>
          <h4 class="text-[10px] uppercase tracking-wider text-gray-400 font-bold mb-1.5">
            Items ({length(@items)})
          </h4>
          <div class="bg-gray-50 rounded-lg overflow-x-auto">
            <table class="w-full text-xs">
              <thead>
                <tr class="bg-gray-100 text-gray-500 uppercase text-[10px]">
                  <th class="text-left px-3 py-1.5 font-semibold">Item</th>
                  <th class="text-center px-2 py-1.5 font-semibold">Qty</th>
                  <th class="text-right px-3 py-1.5 font-semibold">Price</th>
                </tr>
              </thead>
              <tbody>
                <.item_row :for={item <- @items} item={item} />
              </tbody>
            </table>
          </div>
        </div>

        <div>
          <h4 class="text-[10px] uppercase tracking-wider text-gray-400 font-bold mb-1.5">Pricing</h4>
          <div class="bg-gray-50 rounded-lg p-3">
            <.info label="Subtotal" value={"$" <> to_money(@o.subtotal)} />
            <.info label="Delivery Fee" value={"$" <> to_money(@o.delivery_fee)} />
            <.info label="Service Fee" value={"$" <> to_money(@o.service_fee)} />
            <.info :if={not Udo.Picking.tax_pending?(@o)} label="Tax" value={"$" <> to_money(@o.tax)} />
            <.tax_box o={@o} check={@tax_check} errors={@tax_errors} />
            <.info :if={positive?(@o.tip)} label="Tip" value={"$" <> to_money(@o.tip)} />
            <div class="border-t border-gray-200 mt-1 pt-1 flex justify-between text-xs font-bold text-gray-900">
              <span>Total</span>
              <span>${to_money(@o.total_amount)}</span>
            </div>
            <button
              :if={@o.payment_status in ["captured", "refunded"]}
              type="button"
              phx-click="money_ask"
              phx-value-action="refund"
              phx-value-id={@o.id}
              class="mt-2 rounded border border-red-300 px-2 py-1 text-xs font-semibold text-red-700 hover:bg-red-50"
            >
              Refund customer
            </button>
          </div>
        </div>

        <.payout_box :if={@o.payout_status} o={@o} worker={worker_name(@row)} history={@history} />

        <.section title="Order Info">
          <.info label="Order ID" value={@o.id} />
          <.info :if={@o.order_number} label="Order #" value={@o.order_number} />
          <.info label="Status" value={@o.status} />
          <.info label="Payment" value={@o.payment_status} />
          <.info label="Placed at" value={format_time(@o.inserted_at)} />
        </.section>
      </div>
    </div>
    """
  end

  attr :item, :map, required: true

  defp item_row(assigns) do
    i = assigns.item
    images = item_images(i)

    assigns =
      assign(assigns,
        name: i["nameSnapshot"] || i["itemName"] || i["name"] || "Item",
        qty: i["qty"] || i["quantity"] || 1,
        price: i["pricePaid"] || i["totalPrice"] || i["price"] || 0,
        images: images,
        note: i["specialNotes"] || i["specialInstructions"],
        replacements: List.wrap(i["replacements"]),
        modifiers: List.wrap(i["modifiers"]),
        options: List.wrap(i["selectedOptions"])
      )

    ~H"""
    <tr class="border-t border-gray-100">
      <td class="px-3 py-2">
        <div class="flex items-center gap-2">
          <div :if={@images != []} class="flex -space-x-2 flex-shrink-0">
            <img
              :for={src <- @images}
              src={src}
              alt={@name}
              class="w-10 h-10 rounded-lg object-cover bg-gray-100 ring-2 ring-white"
            />
          </div>
          <div class="min-w-0">
            <div class="font-medium text-gray-900">{@name}</div>
            <div :if={@item["note"]} class="text-gray-400 italic mt-0.5">📝 {@item["note"]}</div>
            <div :if={@note} class="text-gray-400 italic mt-0.5">{@note}</div>
            <div :if={@replacements != []} class="text-gray-400 mt-0.5">
              <span class="font-medium text-gray-500">Replacements:</span>
              <span :for={r <- @replacements} class="mr-2">{r["name"] || r["id"]}</span>
            </div>
            <div :if={@modifiers != []} class="text-gray-400 mt-0.5">
              <span :for={m <- @modifiers} class="mr-2">
                +{m["name"]}{if m["price"], do: " ($#{to_money(m["price"])})"}
              </span>
            </div>
            <div :if={@options != []} class="text-gray-400 mt-0.5">{Enum.join(@options, ", ")}</div>
            <div :if={@item["aisle"]} class="text-gray-400 mt-0.5">Aisle: {@item["aisle"]}</div>
          </div>
        </div>
      </td>
      <td class="text-center px-2 py-2 text-gray-600">{@qty}</td>
      <td class="text-right px-3 py-2 text-gray-900 font-medium">${to_money(@price)}</td>
    </tr>
    """
  end

  # What happens to the money, in the "Mark delivered" / "Cancel" box. After the driver shopped,
  # a cancel keeps the charge and the worker still gets paid (Udo.Picking.admin_cancel/2).
  defp confirm_money(%{row: row, to: to} = change) do
    o = row.order
    pay = "$" <> to_string(row.driver_pay)
    shopped? = (Status.rank(o.status) || 0) >= 3
    payout? = is_binary(o.payment_intent_id) and is_binary(o.shopper_id)
    held = "Worker's #{pay} goes on hold for approval."
    worker = if change.autopay and is_binary(o.delivery_photo_url), do: "Worker gets #{pay} now.", else: held

    cond do
      to == "cancelled" and shopped? and payout? ->
        "The customer stays charged $#{to_money(o.total_amount)}. Worker still gets #{pay} (they already shopped). " <>
          if(change.autopay, do: "", else: "It goes on hold for approval. ") <> "Use Refund customer to give money back."

      to == "cancelled" ->
        "The card hold is released."

      payout? ->
        "The card is charged for the order total. " <> worker

      true ->
        "The card is charged for the order total."
    end
  end

  attr :change, :map, required: true

  defp confirm_box(assigns) do
    o = assigns.change.row.order
    cancel? = assigns.change.to == "cancelled"
    assigns = assign(assigns, o: o, cancel?: cancel?, money: confirm_money(assigns.change))

    ~H"""
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
      phx-window-keydown="cancel_confirm"
      phx-key="Escape"
    >
      <form
        id="status-confirm"
        phx-submit="confirm_status"
        phx-change="reason_change"
        phx-click-away="cancel_confirm"
        class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl"
        role="dialog"
        aria-modal="true"
      >
        <h2 class="text-lg font-bold text-gray-900">
          {if @cancel?, do: "Cancel this order?", else: "Mark this order delivered?"}
        </h2>
        <p class="mt-2 text-sm text-gray-600">
          {@o.brand_name || "Order"} #{@o.order_number || @o.id}:
          {String.replace(@o.status || "", "_", " ")} → {@change.to}.
          {@money}
          The customer is notified.
        </p>
        <input
          :if={@cancel?}
          type="text"
          name="reason"
          value={@change.reason}
          maxlength="500"
          placeholder="Reason (optional)"
          class="mt-3 w-full border border-gray-200 rounded-lg px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400"
        />
        <div class="mt-5 flex gap-2">
          <button
            type="button"
            phx-click="cancel_confirm"
            class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100"
          >
            Keep as is
          </button>
          <button
            type="submit"
            class={[
              "flex-1 rounded-xl px-4 py-2.5 text-sm font-bold text-white",
              if(@cancel?, do: "bg-red-600 hover:bg-red-700", else: "bg-green-600 hover:bg-green-700")
            ]}
          >
            {if @cancel?, do: "Cancel order", else: "Mark delivered"}
          </button>
        </div>
      </form>
    </div>
    """
  end

  attr :counts, :map, required: true

  # It buzzes every free online driver once, so it asks first.
  defp resend_box(assigns) do
    ~H"""
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
      phx-window-keydown="resend_all_cancel"
      phx-key="Escape"
    >
      <div
        id="resend-confirm"
        phx-click-away="resend_all_cancel"
        class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl"
        role="dialog"
        aria-modal="true"
      >
        <h2 class="text-lg font-bold text-gray-900">Re-send open orders?</h2>
        <p class="mt-2 text-sm text-gray-600">
          Re-send {@counts.orders} open order{if @counts.orders != 1, do: "s"} to {@counts.drivers} online driver{if @counts.drivers != 1, do: "s"}?
          Their ✕ declines are cleared. Each driver gets one notification. Mock orders and busy drivers are skipped.
        </p>
        <div class="mt-5 flex gap-2">
          <button
            type="button"
            phx-click="resend_all_cancel"
            class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100"
          >
            Cancel
          </button>
          <button
            type="button"
            phx-click="resend_all"
            disabled={@counts.orders == 0}
            class="flex-1 rounded-xl px-4 py-2.5 text-sm font-bold text-white bg-orange-500 hover:bg-orange-600 disabled:opacity-50"
          >
            Re-send
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr :o, :map, required: true
  attr :worker, :string, default: nil
  attr :history, :list, default: []

  # The worker's pay for this order (Udo.Payments.Payouts): the frozen amounts, the state, the
  # Stripe transfer, retries, the buttons for its state, and the money history.
  defp payout_box(assigns) do
    d = assigns.o.payout_details || %{}
    pay = assigns.o.worker_pay_cents || 0
    tip = Udo.Payments.cents(assigns.o.tip || 0)
    assigns = assign(assigns, d: d, pay: pay, tip: tip, base: max(pay - tip, 0))

    ~H"""
    <div id={"payout-#{@o.id}"}>
      <h4 class="text-[10px] uppercase tracking-wider text-gray-400 font-bold mb-1.5">Worker payout</h4>
      <div class="bg-gray-50 rounded-lg p-3 text-xs">
        <.info label="Worker" value={@worker} />
        <.info label="Base pay" value={"$" <> Udo.Payments.cents_to_money(@base)} />
        <.info label="Tip" value={"$" <> Udo.Payments.cents_to_money(@tip)} />
        <.info label="Total" value={"$" <> Udo.Payments.cents_to_money(@pay)} />
        <div class="flex items-start gap-2 py-1">
          <span class="text-xs text-gray-500 w-28 flex-shrink-0">State</span>
          <span class={["text-[10px] font-semibold px-2 py-0.5 rounded-full", payout_color(@o.payout_status)]}>
            {payout_label(@o.payout_status)}
          </span>
        </div>
        <div :if={@o.transfer_id} class="flex items-start gap-2 py-1">
          <span class="text-xs text-gray-500 w-28 flex-shrink-0">Stripe transfer</span>
          <a href={stripe_url("connect/transfers/" <> @o.transfer_id)} target="_blank" rel="noopener"
            class="text-xs text-orange-700 underline break-all">{@o.transfer_id}</a>
        </div>
        <.info :if={@d["attempts"]} label="Tries" value={@d["attempts"]} />
        <.info :if={@d["last_error"]} label="Last problem" value={Payouts.error_text(@d["last_error"])} />
        <.info :if={@o.payout_status == "failed" && @d["next_try_at"]} label="Next try" value={@d["next_try_at"]} />
        <p :if={(@d["short_cents"] || 0) > 0} class="my-1 rounded bg-red-50 p-2 text-red-700">
          Paid ${Udo.Payments.cents_to_money(@d["paid_cents"] || 0)}, short ${Udo.Payments.cents_to_money(@d["short_cents"])}. Top up by hand.
        </p>

        <div class="mt-2 flex flex-wrap gap-2">
          <.money_button :if={@o.payout_status == "on_hold"} action="approve" id={@o.id} label="Approve & pay" main />
          <.money_button :if={@o.payout_status in ["failed", "waiting_for_account"]} action="retry" id={@o.id} label="Retry now" main />
          <.money_button :if={@o.payout_status == "needs_review"} action="pay_now" id={@o.id} label="Pay now" main />
          <.money_button :if={@o.payout_status == "needs_review"} action="resolve" id={@o.id} label="Mark resolved" />
          <.money_button :if={@o.payout_status in ["paid", "needs_review", "resolved"]} action="top_up" id={@o.id} label="Top up worker" />
          <.money_button :if={@o.transfer_id} action="take_back" id={@o.id} label="Take back from worker" />
        </div>

        <div :if={@history != []} class="mt-3 border-t border-gray-200 pt-2">
          <p class="font-semibold text-gray-700 mb-1">History</p>
          <ul class="space-y-1">
            <li :for={e <- @history} class="text-gray-700">
              <span class="text-gray-400">{format_time(e.inserted_at)}</span>
              · {event_label(e)}
              <span :if={e.cents}>· ${Udo.Payments.cents_to_money(e.cents)}</span>
              · {if e.actor == "system", do: "system", else: "admin " <> String.slice(e.actor, 0, 8)}
              <span :if={e.reason}>· “{e.reason}”</span>
              <span :if={e.result && e.result != "ok"} class="text-red-600">· {Payouts.error_text(e.result)}</span>
              <button
                :if={is_nil(e.result) and e.type in ["top_up", "take_back", "refund"]}
                type="button"
                phx-click="check_stripe"
                phx-value-id={e.id}
                class="ml-1 rounded border border-gray-300 px-1.5 py-0.5 font-semibold hover:bg-white"
              >
                Check Stripe
              </button>
            </li>
          </ul>
        </div>
      </div>
    </div>
    """
  end

  attr :action, :string, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :main, :boolean, default: false

  defp money_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="money_ask"
      phx-value-action={@action}
      phx-value-id={@id}
      class={[
        "rounded px-2 py-1 font-semibold",
        if(@main, do: "bg-orange-500 text-white hover:bg-orange-600", else: "border border-gray-300 text-gray-700 hover:bg-white")
      ]}
    >
      {@label}
    </button>
    """
  end

  attr :box, :map, required: true

  # The confirm box for every money button: what will happen, the amount (top up, take back,
  # refund) and a reason. Its token makes a second submit do nothing.
  defp money_box(assigns) do
    amount? = assigns.box.action in ["top_up", "take_back", "refund"]
    assigns = assign(assigns, amount?: amount?, o: assigns.box.order)

    ~H"""
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
      phx-window-keydown="money_cancel"
      phx-key="Escape"
    >
      <form
        id="money-confirm"
        phx-submit="money_confirm"
        phx-click-away="money_cancel"
        class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl"
        role="dialog"
        aria-modal="true"
      >
        <h2 class="text-lg font-bold text-gray-900">{money_title(@box.action)}</h2>
        <p class="mt-2 text-sm text-gray-600">
          {@o.brand_name || "Order"} #{@o.order_number || @o.id}.
          {money_explain(@box.action, @o, @box.worker)}
        </p>
        <p :if={@box.note} class="mt-2 text-sm font-semibold text-gray-800">{@box.note}</p>
        <input
          :if={@amount?}
          type="text"
          name="amount"
          inputmode="decimal"
          required
          value={@box.max_cents && @box.action != "top_up" && Udo.Payments.cents_to_money(@box.max_cents)}
          placeholder="Amount, like 12.50"
          class="mt-3 w-full border border-gray-200 rounded-lg px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400"
        />
        <textarea
          name="reason"
          required
          maxlength="500"
          rows="2"
          placeholder={if @box.action == "resolve", do: "Note: what you did (required)", else: "Reason (required)"}
          class="mt-3 w-full border border-gray-200 rounded-lg px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400"
        ></textarea>
        <div class="mt-5 flex gap-2">
          <button
            type="button"
            phx-click="money_cancel"
            class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100"
          >
            Keep as is
          </button>
          <button
            type="submit"
            phx-disable-with="Working…"
            class="flex-1 rounded-xl px-4 py-2.5 text-sm font-bold text-white bg-orange-600 hover:bg-orange-700"
          >
            {money_title(@box.action)}
          </button>
        </div>
      </form>
    </div>
    """
  end

  defp money_title("approve"), do: "Approve & pay"
  defp money_title("retry"), do: "Retry now"
  defp money_title("pay_now"), do: "Pay now"
  defp money_title("resolve"), do: "Mark resolved"
  defp money_title("top_up"), do: "Top up worker"
  defp money_title("take_back"), do: "Take back from worker"
  defp money_title("refund"), do: "Refund customer"

  defp money_explain(action, o, worker) do
    pay = "$" <> Udo.Payments.cents_to_money(o.worker_pay_cents || 0)
    who = worker || "the worker"

    case action do
      "approve" -> "#{who} gets #{pay} now."
      "retry" -> "Tries to send #{who}'s #{pay} again now."
      "pay_now" -> "Sends #{who}'s #{pay} now (from what's left of the customer's charge)."
      "resolve" -> "Closes this payout. Nothing is sent. Say what you did."
      "top_up" -> "Sends extra money to #{who} from U-DO's own Stripe balance."
      "take_back" -> "Takes money back from #{who}'s Stripe balance."
      "refund" -> "Gives the customer money back. The worker's pay is not touched."
    end
  end

  defp event_label(%{type: "setting_changed", details: d}), do: "#{d["setting"]}: #{d["old"]} → #{d["new"]}"
  defp event_label(%{type: "payout_on_hold", details: d}), do: "on hold (#{hold_why(d["why"])})"
  defp event_label(%{type: "payout_pending"}), do: "set to pay automatically"
  defp event_label(%{type: "approve"}), do: "approved"
  defp event_label(%{type: "retry"}), do: "retried"
  defp event_label(%{type: "pay_now"}), do: "pay now"
  defp event_label(%{type: "resolve"}), do: "marked resolved"
  defp event_label(%{type: "top_up"}), do: "top-up"
  defp event_label(%{type: "take_back"}), do: "take-back"
  defp event_label(%{type: "refund"}), do: "customer refund"
  defp event_label(%{type: "restaurant_no_driver"}), do: "food made, no driver (alert sent)"
  defp event_label(%{type: type}), do: payout_label(type) || String.replace(type, "_", " ")

  defp hold_why("autopay_off"), do: "auto-pay off"
  defp hold_why("no_photo"), do: "no photo"
  defp hold_why("new_worker"), do: "new worker"
  defp hold_why(other), do: other

  attr :title, :string, required: true
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <div>
      <h4 class="text-[10px] uppercase tracking-wider text-gray-400 font-bold mb-1.5">{@title}</h4>
      <div class="bg-gray-50 rounded-lg p-3">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, default: nil

  defp info(assigns) do
    ~H"""
    <div class="flex items-start gap-2 py-1">
      <span class="text-xs text-gray-500 w-28 flex-shrink-0">{@label}</span>
      <span class="text-xs text-gray-900 flex-1 break-all">{blank_dash(@value)}</span>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Small helpers (same rules as the Svelte page)
  # ---------------------------------------------------------------------------

  # Delivered without a photo (driver's "Can't take a photo?"): admins check these.
  defp no_photo?(order), do: order.status == "completed" and order.delivery_no_photo_reason != nil

  defp worker_name(row) do
    case Enum.reject([row[:worker_first_name], row[:worker_last_name]], &(&1 in [nil, ""])) do
      [] -> row[:worker_name]
      parts -> Enum.join(parts, " ")
    end
  end

  defp payout_label("on_hold"), do: "On hold"
  defp payout_label(s) when s in ["pending", "processing"], do: "Paying"
  defp payout_label("paid"), do: "Paid"
  defp payout_label("waiting_for_account"), do: "Waiting for worker's bank setup"
  defp payout_label("failed"), do: "Failed, will retry"
  defp payout_label("needs_review"), do: "Needs review"
  defp payout_label("resolved"), do: "Resolved"
  defp payout_label(_), do: nil

  defp payout_color("on_hold"), do: "bg-amber-100 text-amber-800"
  defp payout_color(s) when s in ["pending", "processing"], do: "bg-blue-100 text-blue-800"
  defp payout_color("paid"), do: "bg-green-100 text-green-800"
  defp payout_color("failed"), do: "bg-orange-100 text-orange-800"
  defp payout_color("needs_review"), do: "bg-red-100 text-red-700"
  defp payout_color(_), do: "bg-gray-100 text-gray-700"

  # A link into the Stripe Dashboard (test mode while the key is a test key).
  defp stripe_url(path) do
    test? = String.starts_with?(to_string(Application.get_env(:udo, :stripe, [])[:secret_key]), "sk_test")
    "https://dashboard.stripe.com/" <> if(test?, do: "test/", else: "") <> path
  end

  defp customer_name(row) do
    case Enum.reject([row.customer_first_name, row.customer_last_name], &(&1 in [nil, ""])) do
      [] -> row.customer_name || row.customer_email
      parts -> Enum.join(parts, " ")
    end
  end

  defp brand_logo(row), do: row.order.brand_logo_url || row.brand_logo

  defp address_line(addr) do
    addr["address"] ||
      case Enum.reject([addr["street"], addr["city"], addr["state"], addr["zip"]], &(&1 in [nil, ""])) do
        [] -> nil
        parts -> Enum.join(parts, ", ")
      end
  end

  defp item_images(i) do
    images = if is_list(i["images"]), do: i["images"], else: []
    single = i["image_url"] || i["image"] || i["imageURL"]

    (if(images != [], do: images, else: List.wrap(single)))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.take(4)
  end

  defp positive?(nil), do: false
  defp positive?(%Decimal{} = d), do: Decimal.gt?(d, 0)
  defp positive?(n) when is_number(n), do: n > 0
  defp positive?(_), do: false

  defp blank_dash(v) when v in [nil, ""], do: "—"
  defp blank_dash(v), do: v

  defp format_time(nil), do: "—"
  defp format_time(dt), do: Calendar.strftime(dt, "%b %-d, %Y, %I:%M %p")

  defp status_color(status) do
    case status do
      "pending" -> "bg-yellow-100 text-yellow-800"
      s when s in ["placed", "confirmed", "accepted"] -> "bg-blue-100 text-blue-800"
      "picking" -> "bg-orange-100 text-orange-800"
      "picked" -> "bg-amber-100 text-amber-800"
      "in_transit" -> "bg-cyan-100 text-cyan-800"
      "completed" -> "bg-green-100 text-green-800"
      "cancelled" -> "bg-red-100 text-red-800"
      _ -> "bg-gray-100 text-gray-800"
    end
  end

  defp type_icon(type) do
    case type do
      "grocery" -> "🛒"
      "restaurant" -> "🍽️"
      "cafe" -> "☕"
      "pharmacy" -> "💊"
      "convenience" -> "🏪"
      "retail" -> "🏬"
      _ -> "📦"
    end
  end
end
