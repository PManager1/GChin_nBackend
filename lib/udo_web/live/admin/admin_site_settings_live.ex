defmodule UdoWeb.AdminSiteSettingsLive do
  use UdoWeb, :live_view

  # /a/sitesettings — site-wide values (Udo.SiteVariables), opened from the
  # "Site Settings" card on /a. One card per part of the site.
  # The ↑/↓ buttons reorder the cards; the order is saved for every admin in
  # Udo.Personalize under "adminSiteSettings" => "rowOrder".

  alias Udo.Payments.{Payouts, Tax}
  alias Udo.SiteVariables

  on_mount {UdoWeb.AdminLive, :require_admin}

  # {title, about, [{key, label, input type, placeholder}]}
  @rows [
    {"All Pages", "Shown on every page: header, browser tab title, Google results.",
     [
       {"company_name", "Company Name", "text", "BigShift"},
       {"site_domain", "Website Address (shown and shared on pages)", "text", "bigshiftco.com"}
     ]},
    {"Home Page", "Fields for the home page are coming soon (tagline, headline, ...).", []},
    {"Contact Us",
     "Phone and email are shown on the /contact page (empty = hidden). " <>
       "Messages from /contact and /claimstore are sent from the Sender Gmail to the Notify email " <>
       "(both private; empty Notify email = the Sender Gmail). The Sender Gmail's App Password is " <>
       "the GMAIL_APP_PASSWORD setting on gigalixir, not here: change the Gmail, make a new App Password.",
     [
       {"contact_phone", "Phone Number", "tel", "202-555-0147"},
       {"contact_email", "Email Address", "email", "help@example.com"},
       {"notify_email", "Notify Email (gets the messages)", "email", "you@gmail.com"},
       {"sender_email", "Sender Gmail (sends the messages)", "email", "sender@gmail.com"}
     ]},
    {"Chat Functionality",
     "Talk to Jay requests are texted to the admin phone right away (never shown on the site; empty = the button is hidden). " <>
       "Call-back hours in DC time, like 9-21: outside them the widget says when Jay will call instead of the 3-minute timer. Empty = always.",
     [
       {"admin_phone", "Admin Phone Number", "tel", "202-555-0147"},
       {"callback_hours", "Call-back Hours (DC time)", "text", "9-21"},
       {"talk_to_jay_pages", "Show the Talk to Jay button on these pages (bottom right)", "pages",
        nil}
     ]},
    {"Content",
     "Text for pages: a name on the left, its value on the right. Pages read it with " <>
       "Udo.SiteVariables.content(\"name\"). Names: letters, numbers, _ and -. Empty rows are skipped.",
     [{"content", "Variables", "content", nil}]}
  ]

  # Card ids ("contact-us", ...) come from the titles.
  @rows_by_id Map.new(@rows, fn {title, _about, _fields} = row ->
                {title |> String.downcase() |> String.replace(" ", "-"), row}
              end)
  # Default order: the Checkout switches card, the Worker payouts card, then the rows above.
  @row_ids [
    "checkout",
    "payouts"
    | Enum.map(@rows, fn {title, _, _} ->
        title |> String.downcase() |> String.replace(" ", "-")
      end)
  ]

  @impl true
  def mount(_params, _session, socket) do
    saved = (Udo.Personalize.get()["adminSiteSettings"] || %{})["rowOrder"]

    {:ok,
     assign(socket,
       page_title: "Site Settings · Admin",
       rows_by_id: @rows_by_id,
       page_choices: UdoWeb.TalkToJay.page_choices(),
       row_order: row_order(saved),
       form: form_values(SiteVariables.get()),
       errors: %{},
       switches: SiteVariables.switches(),
       payout_settings: SiteVariables.payout_settings(),
       payout_changes: Payouts.setting_changes(),
       payout_errors: %{},
       # The "Pause checkout" confirm step: %{orders, days_left} while it's open.
       pause_confirm: nil
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  # Checkout switches (Udo.Payments.Tax). Admin is checked again in each handler.

  # Pausing shows what it does first: how many held cards will wait, and the oldest hold's days left.
  @impl true
  def handle_event("pause_ask", _params, socket) do
    admin_only(socket, fn _admin -> assign(socket, pause_confirm: Tax.pause_preview()) end)
  end

  def handle_event("pause_cancel", _params, socket),
    do: {:noreply, assign(socket, pause_confirm: nil)}

  def handle_event("switch", %{"key" => key, "on" => on}, socket)
      when key in ["checkout_paused", "day5_stopped", "tax_check_strict"] do
    admin_only(socket, fn admin ->
      :ok = Tax.set_switch(key, on == "true", admin)

      socket
      |> assign(switches: SiteVariables.switches(), pause_confirm: nil)
      |> put_flash(:info, switch_message(key, on == "true"))
    end)
  end

  # ↑/↓ on a card: swap it with its neighbor and save the order for everyone.
  def handle_event("move", %{"id" => id, "dir" => dir}, socket) when dir in ["up", "down"] do
    admin_only(socket, fn _admin ->
      order = socket.assigns.row_order
      i = Enum.find_index(order, &(&1 == id))
      j = if dir == "up", do: i && i - 1, else: i && i + 1

      if i && j >= 0 && j < length(order) do
        order = order |> List.replace_at(i, Enum.at(order, j)) |> List.replace_at(j, id)
        Udo.Personalize.update(%{"adminSiteSettings" => %{"rowOrder" => order}})
        assign(socket, row_order: order)
      else
        socket
      end
    end)
  end

  # Keeps what's typed (not saved yet), so moving a card doesn't wipe it.
  def handle_event("typing", %{"v" => params}, socket) do
    {:noreply, assign(socket, form: merge_form(socket.assigns.form, params))}
  end

  # Content card: add an empty row / remove one (saved with the Save button).
  def handle_event("content_add", _params, socket) do
    rows = socket.assigns.form["content"] ++ [%{"name" => "", "value" => ""}]
    {:noreply, assign(socket, form: Map.put(socket.assigns.form, "content", rows))}
  end

  def handle_event("content_remove", %{"i" => i}, socket) do
    rows = List.delete_at(socket.assigns.form["content"], String.to_integer(i))
    {:noreply, assign(socket, form: Map.put(socket.assigns.form, "content", rows))}
  end

  # Worker payouts card: its own small form (not the site settings form). Every change is a
  # money_events row with the admin, the old and the new value (Udo.Payments.Payouts.set_number/3).
  def handle_event("save_payouts", %{"p" => params}, socket) do
    admin_only(socket, fn admin ->
      errors =
        for key <- ["payout_hold_hours", "new_worker_held_jobs"], Map.has_key?(params, key),
            {:error, reason} <- [Payouts.set_number(key, params[key], admin)],
            into: %{},
            do: {key, reason}

      socket =
        assign(socket, payout_settings: SiteVariables.payout_settings(), payout_changes: Payouts.setting_changes(),
          payout_errors: errors)

      if errors == %{},
        do: put_flash(socket, :info, "Payout settings saved. They apply to the next finished job."),
        else: put_flash(socket, :error, "Fix the boxes in red. The others were saved.")
    end)
  end

  def handle_event("save", %{"v" => params}, socket) do
    case SiteVariables.update(params) do
      {:ok, values} ->
        {:noreply,
         socket
         |> assign(form: form_values(values), errors: %{})
         |> put_flash(:info, "Site settings saved.")}

      {:error, errors} when is_map(errors) ->
        {:noreply,
         socket
         |> assign(form: merge_form(socket.assigns.form, params), errors: errors)
         |> put_flash(:error, "Fix the boxes in red. Nothing was saved.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Couldn't save. Please try again.")}
    end
  end

  defp admin_only(socket, fun) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin),
      do: {:noreply, fun.(admin)},
      else: {:noreply, put_flash(socket, :error, "Admins only.")}
  end

  defp switch_message("checkout_paused", true),
    do: "Checkout is paused. No new orders; picked orders wait to be charged."

  defp switch_message("checkout_paused", false), do: "Checkout is back on."
  defp switch_message("day5_stopped", true), do: "Day-5 charges are stopped."
  defp switch_message("day5_stopped", false), do: "Day-5 charges are back on."
  defp switch_message("tax_check_strict", true), do: "Strict tax check is on. Old app builds must update to check out."
  defp switch_message("tax_check_strict", false), do: "Strict tax check is off. Old app builds can check out (Stripe's tax)."

  # Saved ids that still exist, then any card added since (at the end).
  defp row_order(saved) when is_list(saved) do
    saved = Enum.filter(Enum.uniq(saved), &(&1 in @row_ids))
    saved ++ (@row_ids -- saved)
  end

  defp row_order(_saved), do: @row_ids

  # Content is shown as a list of rows (sorted by name, at least one so there's a box to type in).
  defp form_values(values) do
    rows =
      (values["content"] || %{})
      |> Enum.sort()
      |> Enum.map(fn {name, value} -> %{"name" => name, "value" => value} end)

    values
    |> Map.new(fn {key, value} -> {key, value || ""} end)
    |> Map.put("content", if(rows == [], do: [%{"name" => "", "value" => ""}], else: rows))
  end

  # Form params → form state. Content arrives as %{"0" => %{"name", "value"}, ...}: back to a list.
  defp merge_form(form, params) do
    case params do
      %{"content" => %{} = rows} ->
        list =
          rows
          |> Enum.filter(fn {i, row} -> is_map(row) and Integer.parse(i) != :error end)
          |> Enum.sort_by(fn {i, _row} -> String.to_integer(i) end)
          |> Enum.map(fn {_i, row} -> Map.take(row, ["name", "value"]) end)

        form |> Map.merge(params) |> Map.put("content", list)

      _ ->
        Map.merge(form, params)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl mx-auto">
      <%!-- The form wraps the header too, so the top-right Save is a normal submit button. --%>
      <form id="site-settings-form" phx-submit="save" phx-change="typing" class="space-y-6">
        <div>
          <div class="flex items-center gap-3 mb-1">
            <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  stroke-width="2"
                  d="M15 19l-7-7 7-7"
                />
              </svg>
            </.link>
            <h1 class="text-2xl font-bold text-gray-900">🌐 Site Settings</h1>
            <button
              type="submit"
              id="save-top"
              class="ml-auto px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600"
            >
              Save site settings
            </button>
          </div>
          <p class="text-sm text-gray-500">
            Site-wide info. Changes show on the live site within about a minute.
          </p>
        </div>

        <div :for={{id, i} <- Enum.with_index(@row_order)} id={"row-" <> id} class="relative">
          <div class="absolute top-3 right-3 flex gap-1">
            <button
              type="button"
              phx-click="move"
              phx-value-id={id}
              phx-value-dir="up"
              disabled={i == 0}
              aria-label="Move up"
              class="w-8 h-8 rounded-lg border border-gray-200 bg-white text-gray-600 hover:bg-gray-50 disabled:opacity-30"
            >
              ↑
            </button>
            <button
              type="button"
              phx-click="move"
              phx-value-id={id}
              phx-value-dir="down"
              disabled={i == length(@row_order) - 1}
              aria-label="Move down"
              class="w-8 h-8 rounded-lg border border-gray-200 bg-white text-gray-600 hover:bg-gray-50 disabled:opacity-30"
            >
              ↓
            </button>
          </div>
          <.checkout_card :if={id == "checkout"} switches={@switches} pause_confirm={@pause_confirm} />
          <.payouts_card
            :if={id == "payouts"}
            settings={@payout_settings}
            changes={@payout_changes}
            errors={@payout_errors}
          />
          <.settings_card
            :if={id not in ["checkout", "payouts"]}
            row={@rows_by_id[id]}
            page_choices={@page_choices}
            form={@form}
            errors={@errors}
          />
        </div>

        <button
          type="submit"
          id="save-bottom"
          class="px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600"
        >
          Save site settings
        </button>
      </form>
      <%!-- The Worker payouts card's inputs belong to this form (form="payouts-form"), so they're
           saved on their own, not with the site settings. --%>
      <form id="payouts-form" phx-submit="save_payouts"></form>
    </div>
    """
  end

  attr :settings, :map, required: true
  attr :changes, :list, default: []
  attr :errors, :map, default: %{}

  # Worker payouts (Udo.Payments.Payouts): the auto-pay switch (on /a/orders), the hold window
  # and the new-worker trial, and who changed what.
  defp payouts_card(assigns) do
    ~H"""
    <div class="rounded-2xl border border-gray-200 bg-white p-5 pr-24">
      <h2 class="font-semibold text-gray-900">Worker payouts</h2>
      <p class="text-sm text-gray-500 mb-4">
        Auto-pay workers is <span class="font-semibold">{if @settings.autopay, do: "ON", else: "OFF"}</span>
        (switch it on <.link navigate={~p"/a/orders"} class="text-orange-600 underline">Orders</.link>).
        With it ON, a delivered job with a photo pays the worker automatically, after the hold window.
        The numbers apply to the next finished job. 0 = off.
      </p>

      <div class="grid gap-4 sm:grid-cols-2">
        <label class="block text-sm">
          <span class="font-medium text-gray-700">Hold window (hours after the job finishes)</span>
          <input
            type="number"
            min="0"
            max="720"
            name="p[payout_hold_hours]"
            form="payouts-form"
            value={@settings.hold_hours}
            class={["mt-1 w-full rounded-lg border px-3 py-2", @errors["payout_hold_hours"] && "border-red-500"]}
          />
          <span :if={@errors["payout_hold_hours"]} class="text-xs text-red-600">{@errors["payout_hold_hours"]}</span>
        </label>
        <label class="block text-sm">
          <span class="font-medium text-gray-700">New workers: first N jobs always held</span>
          <input
            type="number"
            min="0"
            max="50"
            name="p[new_worker_held_jobs]"
            form="payouts-form"
            value={@settings.trial_jobs}
            class={["mt-1 w-full rounded-lg border px-3 py-2", @errors["new_worker_held_jobs"] && "border-red-500"]}
          />
          <span :if={@errors["new_worker_held_jobs"]} class="text-xs text-red-600">{@errors["new_worker_held_jobs"]}</span>
        </label>
      </div>
      <button
        type="submit"
        form="payouts-form"
        id="save-payouts"
        class="mt-3 px-4 py-2 rounded-lg bg-gray-800 text-white text-sm font-semibold hover:bg-gray-900"
      >
        Save payout settings
      </button>

      <div :if={@changes != []} class="mt-4 border-t border-gray-100 pt-3 text-xs text-gray-600">
        <p class="font-semibold text-gray-700 mb-1">Latest changes</p>
        <p :for={e <- @changes}>
          {Calendar.strftime(e.inserted_at, "%b %-d, %Y %I:%M %p")} UTC · {e.details["setting"]}:
          {e.details["old"]} → {e.details["new"]} · admin {String.slice(e.actor, 0, 8)}
        </p>
      </div>
    </div>
    """
  end

  attr :switches, :map, required: true
  attr :pause_confirm, :map, default: nil

  # Checkout switches (Udo.Payments.Tax): emergency stop for tax and payments.
  defp checkout_card(assigns) do
    ~H"""
    <div class="rounded-2xl border border-red-200 bg-white p-5 pr-24">
      <h2 class="font-semibold text-gray-900">Checkout</h2>
      <p class="text-sm text-gray-500 mb-4">
        Emergency stop for tax and payments. Pausing blocks new card holds and orders on the web and in the apps
        ("We're paused"), and picked orders wait to be charged until it's back on.
      </p>

      <div class="flex flex-wrap items-center gap-3">
        <span class="text-sm font-semibold">
          Pause checkout: {if @switches["checkout_paused"],
            do: "ON since #{@switches["checkout_paused"]["at"]}",
            else: "off"}
        </span>
        <button
          :if={!@switches["checkout_paused"] && !@pause_confirm}
          id="pause-ask"
          type="button"
          phx-click="pause_ask"
          class="px-3 py-1.5 rounded-lg bg-red-600 text-white text-sm font-semibold hover:bg-red-700"
        >
          Pause checkout
        </button>
        <button
          :if={@switches["checkout_paused"]}
          id="pause-off"
          type="button"
          phx-click="switch"
          phx-value-key="checkout_paused"
          phx-value-on="false"
          class="px-3 py-1.5 rounded-lg bg-green-600 text-white text-sm font-semibold hover:bg-green-700"
        >
          Turn checkout back on
        </button>
      </div>

      <div
        :if={@pause_confirm}
        id="pause-confirm"
        class="mt-3 rounded-lg bg-red-50 p-3 text-sm text-red-800"
      >
        {@pause_confirm.orders} order(s) with a held card will wait to be charged. The oldest card hold expires in {@pause_confirm.days_left} day(s).
        <div class="mt-2 flex gap-2">
          <button
            id="pause-yes"
            type="button"
            phx-click="switch"
            phx-value-key="checkout_paused"
            phx-value-on="true"
            class="px-3 py-1.5 rounded-lg bg-red-600 text-white font-semibold"
          >Yes, pause</button>
          <button
            type="button"
            phx-click="pause_cancel"
            class="px-3 py-1.5 rounded-lg bg-white border font-semibold"
          >Cancel</button>
        </div>
      </div>

      <div class="mt-4 flex flex-wrap items-center gap-3">
        <span class="text-sm font-semibold">
          Also stop day-5 charges: {if @switches["day5_stopped"],
            do: "ON since #{@switches["day5_stopped"]["at"]}",
            else: "off"}
        </span>
        <button
          id="day5-switch"
          type="button"
          phx-click="switch"
          phx-value-key="day5_stopped"
          phx-value-on={to_string(!@switches["day5_stopped"])}
          data-confirm={
            if !@switches["day5_stopped"],
              do: "Stop day-5 charges? Orders near the end of their card hold won't be charged."
          }
          class="px-3 py-1.5 rounded-lg border border-red-300 text-red-700 text-sm font-semibold hover:bg-red-50"
        >
          {if @switches["day5_stopped"],
            do: "Turn day-5 charges back on",
            else: "Stop day-5 charges"}
        </button>
      </div>
      <p class="mt-1 text-xs text-gray-500">
        Only for a bug in the charging code. Day 5: an order still without its final Stripe tax 5 days into its card hold
        is charged with the tax Stripe gave at checkout.
      </p>

      <div class="mt-4 flex flex-wrap items-center gap-3">
        <span class="text-sm font-semibold">
          Strict tax check: {if @switches["tax_check_strict"],
            do: "ON since #{@switches["tax_check_strict"]["at"]}",
            else: "off"}
        </span>
        <button
          id="tax-strict-switch"
          type="button"
          phx-click="switch"
          phx-value-key="tax_check_strict"
          phx-value-on={to_string(!@switches["tax_check_strict"])}
          data-confirm={
            if !@switches["tax_check_strict"],
              do: "Turn on? App builds that don't send the tax they showed will be asked to update. Only do this after the new apps are out and the min version is raised."
          }
          class="px-3 py-1.5 rounded-lg border border-gray-300 text-sm font-semibold hover:bg-gray-50"
        >
          {if @switches["tax_check_strict"], do: "Turn strict check off", else: "Turn strict check on"}
        </button>
      </div>
      <p class="mt-1 text-xs text-gray-500">
        Off: an old app that doesn't send the tax it showed can still check out; the card hold uses Stripe's tax.
        On: those builds are asked to update. Turn on after the new iOS and Android customer apps are out and the min version is raised.
      </p>
    </div>
    """
  end

  attr :row, :any, required: true
  attr :page_choices, :list, required: true
  attr :form, :map, required: true
  attr :errors, :map, required: true

  defp settings_card(assigns) do
    {title, about, fields} = assigns.row
    assigns = assign(assigns, title: title, about: about, fields: fields)

    ~H"""
    <div class="rounded-2xl border border-gray-200 bg-white p-5">
      <h2 class="font-semibold text-gray-900 pr-20">{@title}</h2>
      <p class="text-sm text-gray-500 mb-4">{@about}</p>
      <div :if={@fields != []} class="grid grid-cols-1 sm:grid-cols-2 gap-4">
        <div
          :for={{key, label, type, placeholder} <- @fields}
          class={["block text-xs text-gray-600", type in ["pages", "content"] && "sm:col-span-2"]}
        >
          <.content_rows :if={type == "content"} rows={@form[key]} />
          <.pages_dropdown
            :if={type == "pages"}
            key={key}
            label={label}
            selected={List.wrap(@form[key])}
            choices={@page_choices}
          />
          <label :if={type not in ["pages", "content"]} class="block">
            {label}
            <input
              type={type}
              id={"v-" <> key}
              data-phone={type == "tel"}
              phx-hook={type == "tel" && "PhoneMask"}
              name={"v[#{key}]"}
              value={@form[key]}
              placeholder={placeholder}
              class={[
                "mt-1 w-full rounded-lg border bg-white px-3 py-2 text-sm text-gray-900",
                @errors[key] && "border-red-400",
                !@errors[key] && "border-gray-200"
              ]}
            />
          </label>
          <span :if={@errors[key]} class="block mt-1 text-xs text-red-600">{@errors[key]}</span>
          <span
            :if={key == "sender_email"}
            id="gmail-password-status"
            class={[
              "block mt-1 text-xs",
              if(Udo.Mailer.password_set?(), do: "text-green-700", else: "text-red-600")
            ]}
          >
            {if Udo.Mailer.password_set?(),
              do: "App Password is set on the server.",
              else: "App Password missing: set GMAIL_APP_PASSWORD on gigalixir."}
          </span>
        </div>
      </div>
    </div>
    """
  end

  attr :rows, :list, required: true

  # Content card: name box on the left, value box on the right, ✕ to remove a row.
  # The hidden "none" makes removing every row still arrive (and clear the list).
  defp content_rows(assigns) do
    ~H"""
    <div id="content-rows">
      <input type="hidden" name="v[content][none]" value="" />
      <div class="grid grid-cols-[1fr_2fr_auto] gap-2 mb-1">
        <span>Name</span>
        <span>Value</span>
        <span class="w-8"></span>
      </div>
      <div
        :for={{row, i} <- Enum.with_index(@rows)}
        id={"content-row-#{i}"}
        class="grid grid-cols-[1fr_2fr_auto] gap-2 mb-2"
      >
        <input
          type="text"
          name={"v[content][#{i}][name]"}
          value={row["name"]}
          placeholder="home_tagline"
          class="w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm font-mono text-gray-900"
        />
        <input
          type="text"
          name={"v[content][#{i}][value]"}
          value={row["value"]}
          placeholder="Groceries in under an hour"
          class="w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
        />
        <button
          type="button"
          phx-click="content_remove"
          phx-value-i={i}
          aria-label="Remove row"
          class="w-8 h-9 rounded-lg border border-gray-200 bg-white text-gray-500 hover:bg-gray-50"
        >
          ✕
        </button>
      </div>
      <button
        type="button"
        id="content-add"
        phx-click="content_add"
        class="mt-1 px-3 py-1.5 rounded-lg border border-gray-200 bg-white text-sm text-gray-700 hover:bg-gray-50"
      >
        + Add variable
      </button>
    </div>
    """
  end

  attr :key, :string, required: true
  attr :label, :string, required: true
  attr :selected, :list, required: true
  attr :choices, :list, required: true

  # Dropdown of checkboxes. JS.toggle keeps it open across re-renders; a click outside closes it.
  # The hidden "" makes an empty pick still arrive (and clear the list).
  defp pages_dropdown(assigns) do
    assigns =
      assign(assigns,
        count: Enum.count(assigns.choices, fn {path, _} -> path in assigns.selected end)
      )

    ~H"""
    <div class="relative" phx-click-away={JS.hide(to: "#pages-list-#{@key}")}>
      <span class="block">{@label}</span>
      <button
        type="button"
        id={"pages-button-#{@key}"}
        phx-click={JS.toggle(to: "#pages-list-#{@key}")}
        class="mt-1 w-full flex items-center justify-between rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
      >
        <span>{if @count == 1, do: "1 page selected", else: "#{@count} pages selected"}</span>
        <span aria-hidden="true">▾</span>
      </button>
      <div
        id={"pages-list-" <> @key}
        class="hidden absolute z-20 mt-1 w-full max-h-72 overflow-y-auto rounded-lg border border-gray-200 bg-white p-2 shadow-lg"
      >
        <input type="hidden" name={"v[#{@key}][]"} value="" />
        <label
          :for={{path, text} <- @choices}
          class="flex items-center gap-2 rounded px-2 py-1.5 text-sm text-gray-800 hover:bg-gray-50"
        >
          <input type="checkbox" name={"v[#{@key}][]"} value={path} checked={path in @selected} />
          <span class="font-mono text-xs">{text}</span>
        </label>
      </div>
    </div>
    """
  end
end
