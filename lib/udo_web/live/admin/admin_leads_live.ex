defmodule UdoWeb.AdminLeadsLive do
  use UdoWeb, :live_view

  # /a/leads — people who asked us to get in touch (Udo.Leads): Talk to Jay call-back
  # requests and "Request a restaurant" (home page) so far. Call them (tap the phone), then
  # check them off. "Most requested restaurants" counts the restaurant requests.
  # Open leads first, newest first; done ones dimmed below. Filters live in the URL,
  # so /a/leads?kind=restaurant can be bookmarked. Seat claims get "Confirm store" (after the
  # call: city and state, then name and zip lock) and, if needed, "Link to account".
  # "Add lead" adds one by hand (source "manual"); "Edit" fixes name, phone, email, kind, note,
  # city and the other details its source has (Leads.edit_fields/1).

  alias Udo.Leads

  on_mount {UdoWeb.AdminLive, :require_admin}

  @page_size 50

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Leads · Admin",
       limit: @page_size,
       kinds: Udo.Lead.kinds(),
       sources: Leads.sources(),
       confirming: nil,
       confirm_error: nil,
       editing: nil,
       lead_form: %{},
       lead_fields: [],
       edit_error: nil
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = Map.take(params, ["source", "kind"])
    {:noreply, socket |> assign(filters: filters, limit: @page_size) |> load()}
  end

  defp load(socket) do
    leads = Leads.list(socket.assigns.filters, socket.assigns.limit)

    assign(socket,
      open: Enum.filter(leads, &(&1.status == "open")),
      done: Enum.filter(leads, &(&1.status == "done")),
      repeats: Leads.repeat_counts(leads),
      top_requests: Leads.top_restaurant_requests(),
      more?: length(leads) == socket.assigns.limit
    )
  end

  @impl true
  def handle_event("filter", params, socket) do
    query = params |> Map.take(["source", "kind"]) |> Enum.reject(fn {_k, v} -> v == "" end)
    {:noreply, push_patch(socket, to: ~p"/a/leads?#{query}")}
  end

  def handle_event("more", _params, socket) do
    {:noreply, socket |> assign(limit: socket.assigns.limit + @page_size) |> load()}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    admin_only(socket, fn admin ->
      case Leads.toggle_check(id, admin.id) do
        {:ok, %{status: "done"}} ->
          socket |> load() |> put_flash(:info, "Marked as called. Moved to Done.")

        {:ok, _} ->
          socket |> load() |> put_flash(:info, "Moved back to open.")

        _ ->
          load(socket)
      end
    end)
  end

  def handle_event("confirm_open", %{"id" => id}, socket) do
    lead = Enum.find(socket.assigns.open ++ socket.assigns.done, &(&1.id == id))
    {:noreply, assign(socket, confirming: lead, confirm_error: nil)}
  end

  def handle_event("confirm_cancel", _params, socket),
    do: {:noreply, assign(socket, confirming: nil, confirm_error: nil)}

  def handle_event("confirm_seat", params, socket) do
    admin_only(socket, fn admin ->
      case Leads.confirm_seat(socket.assigns.confirming.id, admin.id, params) do
        {:ok, lead} ->
          msg = if lead.data["user_id"], do: "Store confirmed and linked to their account.", else: "Store confirmed. It links when they log in."
          socket |> assign(confirming: nil) |> load() |> put_flash(:info, msg)

        {:error, :invalid, message} ->
          assign(socket, confirm_error: message)

        {:error, _} ->
          socket |> assign(confirming: nil) |> load() |> put_flash(:error, "Lead not found.")
      end
    end)
  end

  def handle_event("link_seat", %{"id" => id}, socket) do
    admin_only(socket, fn _admin ->
      case Leads.link_seat_by_phone(id) do
        {:ok, _} -> socket |> load() |> put_flash(:info, "Linked to their account.")
        {:error, :no_account} -> put_flash(socket, :error, "No account with this phone yet. It links when they log in.")
        {:error, :linked_to_other} -> put_flash(socket, :error, "This seat is already linked to another account.")
        {:error, _} -> put_flash(socket, :error, "Couldn't link this seat.")
      end
    end)
  end

  def handle_event("lead_new", _params, socket) do
    form = %{"name" => "", "phone" => "", "email" => "", "kind" => "other", "note" => "", "city" => ""}

    {:noreply,
     assign(socket, editing: :new, lead_form: form, lead_fields: Leads.edit_fields("manual"), edit_error: nil)}
  end

  def handle_event("lead_edit", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.open ++ socket.assigns.done, &(&1.id == id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Lead not found.")}

      lead ->
        fields = Leads.edit_fields(lead.source)

        form =
          Map.merge(
            Map.new(fields, &{&1, to_string(lead.data[&1])}),
            %{
              "name" => lead.name,
              "phone" => Leads.format_phone(lead.phone),
              "email" => lead.email || "",
              "kind" => lead.kind,
              "note" => lead.data["note"] || ""
            }
          )

        {:noreply, assign(socket, editing: lead, lead_form: form, lead_fields: fields, edit_error: nil)}
    end
  end

  def handle_event("lead_cancel", _params, socket),
    do: {:noreply, assign(socket, editing: nil, edit_error: nil)}

  def handle_event("lead_save", %{"lead" => params}, socket) do
    admin_only(socket, fn admin ->
      result =
        case socket.assigns.editing do
          :new -> Leads.add_lead(params, admin.id)
          %Udo.Lead{id: id} -> Leads.edit_lead(id, params)
          nil -> {:error, :not_found}
        end

      case result do
        {:ok, _lead} ->
          msg = if socket.assigns.editing == :new, do: "Lead added.", else: "Lead saved."
          socket |> assign(editing: nil) |> load() |> put_flash(:info, msg)

        {:error, :invalid, message} ->
          assign(socket, lead_form: params, edit_error: message)

        {:error, _} ->
          socket |> assign(editing: nil) |> load() |> put_flash(:error, "Lead not found.")
      end
    end)
  end

  def handle_event("delete", %{"id" => id}, socket) do
    admin_only(socket, fn _admin ->
      Leads.delete(id)
      socket |> load() |> put_flash(:info, "Lead deleted.")
    end)
  end

  defp admin_only(socket, fun) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin),
      do: {:noreply, fun.(admin)},
      else: {:noreply, put_flash(socket, :error, "Admins only.")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">📇 Leads</h1>
        <button
          id="lead-new"
          type="button"
          phx-click="lead_new"
          class="ml-auto px-4 py-2 rounded-lg text-sm font-semibold bg-orange-500 text-white hover:bg-orange-600"
        >
          + Add lead
        </button>
      </div>
      <p class="text-sm text-gray-500 mb-4">
        {length(@open)} open. Tap a phone to call, then check it off.
      </p>

      <form id="leads-filter" phx-change="filter" class="flex flex-wrap gap-3 mb-6">
        <select name="source" class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
          <option value="">All sources</option>
          <option :for={s <- @sources} value={s} selected={@filters["source"] == s}>{s}</option>
        </select>
        <select name="kind" class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
          <option value="">All kinds</option>
          <option :for={k <- @kinds} value={k} selected={@filters["kind"] == k}>{k}</option>
        </select>
      </form>

      <div :if={@top_requests != []} id="top-requests" class="mb-6 bg-white rounded-xl border border-gray-200 p-4">
        <h2 class="text-sm font-semibold uppercase tracking-wide text-gray-500 mb-3">Most requested restaurants</h2>
        <ol class="grid gap-1.5 text-sm">
          <li :for={r <- @top_requests} class="flex justify-between gap-4">
            <span class="text-gray-900">{r.name} <span class="text-gray-500 font-mono text-xs">· {r.zip}</span></span>
            <span class="font-semibold text-gray-900">{r.count} {if r.count == 1, do: "request", else: "requests"}</span>
          </li>
        </ol>
      </div>

      <.leads_table id="leads-open" leads={@open} repeats={@repeats} empty="No open leads." />

      <div :if={@done != []} class="mt-8 opacity-60">
        <h2 class="text-sm font-semibold uppercase tracking-wide text-gray-500 mb-2">Done</h2>
        <.leads_table id="leads-done" leads={@done} repeats={@repeats} empty="" />
      </div>

      <div
        :if={@confirming}
        id="confirm-seat"
        class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
        phx-window-keydown="confirm_cancel"
        phx-key="escape"
      >
        <form
          id="confirm-seat-form"
          phx-submit="confirm_seat"
          class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl"
          role="dialog"
          aria-modal="true"
          aria-labelledby="confirm-seat-title"
        >
          <h2 id="confirm-seat-title" class="text-lg font-bold text-gray-900">Confirm {@confirming.data["restaurant"]}</h2>
          <p class="mt-1 text-sm text-gray-600">
            Zip {@confirming.data["zip"]}. After this, the name, zip, city and state are locked. The owner can still fix the street and suite.
          </p>
          <label class="mt-4 block text-sm font-semibold text-gray-700" for="confirm-city">City</label>
          <input id="confirm-city" name="city" required maxlength="60" value={Leads.city_for_zip(@confirming.data["zip"])} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
          <label class="mt-3 block text-sm font-semibold text-gray-700" for="confirm-state">State</label>
          <input id="confirm-state" name="state" required maxlength="2" value={Leads.state_for_zip(@confirming.data["zip"])} class="mt-1 w-24 rounded-lg border border-gray-300 px-3 py-2 text-sm uppercase" />
          <p :if={@confirm_error} id="confirm-error" class="mt-3 text-sm font-semibold text-red-600">{@confirm_error}</p>
          <div class="mt-5 flex gap-2">
            <button class="flex-1 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700" phx-disable-with="Confirming…">Confirm store</button>
            <button type="button" phx-click="confirm_cancel" class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100">Cancel</button>
          </div>
        </form>
      </div>

      <div
        :if={@editing}
        id="lead-modal"
        class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
        phx-window-keydown="lead_cancel"
        phx-key="escape"
      >
        <form
          id="lead-form"
          phx-submit="lead_save"
          class="w-full max-w-sm max-h-[90vh] overflow-y-auto rounded-2xl bg-white p-6 shadow-xl"
          role="dialog"
          aria-modal="true"
          aria-labelledby="lead-form-title"
        >
          <h2 id="lead-form-title" class="text-lg font-bold text-gray-900">
            {if @editing == :new, do: "Add lead", else: "Edit lead"}
          </h2>
          <label class="mt-4 block text-sm font-semibold text-gray-700" for="lead-name">Name</label>
          <input id="lead-name" name="lead[name]" required maxlength="60" value={@lead_form["name"]} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
          <label class="mt-3 block text-sm font-semibold text-gray-700" for="lead-phone">Phone</label>
          <input id="lead-phone" name="lead[phone]" type="tel" maxlength="20" placeholder="(202) 555-0147" value={@lead_form["phone"]} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
          <label class="mt-3 block text-sm font-semibold text-gray-700" for="lead-email">Email</label>
          <input id="lead-email" name="lead[email]" type="email" maxlength="160" value={@lead_form["email"]} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
          <label class="mt-3 block text-sm font-semibold text-gray-700" for="lead-kind">Kind</label>
          <select id="lead-kind" name="lead[kind]" class="mt-1 w-full rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm">
            <option :for={k <- @kinds} value={k} selected={@lead_form["kind"] == k}>{k}</option>
          </select>
          <div :for={key <- @lead_fields}>
            <label class="mt-3 block text-sm font-semibold text-gray-700" for={"lead-#{key}"}>{field_label(key)}</label>
            <input id={"lead-#{key}"} name={"lead[#{key}]"} value={@lead_form[key]} class={["mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm", key == "state" && "uppercase"]} />
          </div>
          <label class="mt-3 block text-sm font-semibold text-gray-700" for="lead-note">Note</label>
          <textarea id="lead-note" name="lead[note]" rows="3" maxlength="500" class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm">{@lead_form["note"]}</textarea>
          <p :if={@edit_error} id="lead-error" class="mt-3 text-sm font-semibold text-red-600">{@edit_error}</p>
          <div class="mt-5 flex gap-2">
            <button class="flex-1 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700" phx-disable-with="Saving…">Save</button>
            <button type="button" phx-click="lead_cancel" class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100">Cancel</button>
          </div>
        </form>
      </div>

      <button
        :if={@more?}
        id="leads-more"
        type="button"
        phx-click="more"
        class="mt-6 px-4 py-2 rounded-lg border border-gray-200 bg-white text-sm font-semibold hover:bg-gray-50"
      >
        Load more
      </button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :leads, :list, required: true
  attr :repeats, :map, required: true
  attr :empty, :string, required: true

  defp leads_table(assigns) do
    ~H"""
    <div id={@id} class="bg-white rounded-xl border border-gray-200 overflow-hidden">
      <div class="overflow-x-auto">
        <table class="w-full text-sm">
          <thead>
            <tr class="bg-gray-50 border-b border-gray-200">
              <th class="text-left px-4 py-3 font-semibold text-gray-700">Name</th>
              <th class="text-left px-4 py-3 font-semibold text-gray-700">Phone</th>
              <th class="text-left px-4 py-3 font-semibold text-gray-700">Date / Time</th>
              <th class="text-left px-4 py-3 font-semibold text-gray-700">Source page</th>
              <th class="text-left px-4 py-3 font-semibold text-gray-700">Kind</th>
              <th class="px-4 py-3"></th>
            </tr>
          </thead>
          <tbody>
            <tr :if={@leads == [] and @empty != ""}>
              <td colspan="6" class="text-center px-4 py-8 text-gray-400">{@empty}</td>
            </tr>
            <tr :for={l <- @leads} id={"lead-#{l.id}"} class="border-b border-gray-100">
              <td class="px-4 py-3 text-gray-900">
                {l.name}
                <span
                  :if={(@repeats[l.id] || 1) > 1}
                  class="ml-1 text-xs font-medium text-amber-700 bg-amber-50 px-2 py-0.5 rounded-full"
                >
                  {ordinal(@repeats[l.id])} request
                </span>
                <span
                  :if={l.data["text"] == "failed"}
                  class="ml-1 text-xs font-semibold text-white bg-red-600 px-2 py-0.5 rounded-full"
                >
                  Text failed
                </span>
                <p :if={l.data["city"]} class="mt-0.5 text-xs text-gray-500">📍 {l.data["city"]}{if l.data["state"], do: ", #{l.data["state"]}"}</p>
                <p :if={l.data["note"]} class="mt-0.5 text-xs text-gray-500 whitespace-pre-line">{l.data["note"]}</p>
              </td>
              <td class="px-4 py-3">
                <a
                  :if={l.phone}
                  href={"tel:+1" <> l.phone}
                  class="text-orange-600 font-semibold hover:underline"
                >
                  {Leads.format_phone(l.phone)}
                </a>
                <span :if={!l.phone && l.email}>{l.email}</span>
              </td>
              <td class="px-4 py-3 text-gray-700">{format_time(l.inserted_at)}</td>
              <td class="px-4 py-3 text-gray-700 font-mono text-xs" title={l.data["address"]}>{source_detail(l)}</td>
              <td class="px-4 py-3 text-gray-700">{l.kind} · {l.source}</td>
              <td class="px-4 py-3">
                <div class="flex items-center justify-end gap-3">
                  <button
                    :if={l.source == "seat_claim" && !l.data["confirmed_at"]}
                    type="button"
                    phx-click="confirm_open"
                    phx-value-id={l.id}
                    data-role="confirm-store"
                    class="px-3 py-1 rounded-lg text-xs font-semibold bg-orange-500 text-white hover:bg-orange-600 whitespace-nowrap"
                  >
                    Confirm store
                  </button>
                  <button
                    :if={l.source == "seat_claim" && l.data["confirmed_at"] && !l.data["user_id"]}
                    type="button"
                    phx-click="link_seat"
                    phx-value-id={l.id}
                    data-role="link-seat"
                    class="px-3 py-1 rounded-lg text-xs font-semibold border border-orange-500 text-orange-600 hover:bg-orange-50 whitespace-nowrap"
                  >
                    Link to account
                  </button>
                  <%!-- Same as the checkmark: done leads move to the Done section below. --%>
                  <button
                    type="button"
                    phx-click="toggle"
                    phx-value-id={l.id}
                    data-role="called"
                    class={[
                      "px-3 py-1 rounded-lg text-xs font-semibold",
                      l.status == "done" && "border border-gray-300 text-gray-600 hover:bg-gray-50",
                      l.status != "done" && "bg-green-600 text-white hover:bg-green-700"
                    ]}
                  >
                    {if l.status == "done", do: "Undo", else: "Called"}
                  </button>
                  <button
                    type="button"
                    phx-click="lead_edit"
                    phx-value-id={l.id}
                    data-role="edit"
                    class="text-xs text-gray-500 hover:text-gray-900"
                  >
                    Edit
                  </button>
                  <button
                    type="button"
                    phx-click="delete"
                    phx-value-id={l.id}
                    data-confirm={"Delete the lead for #{l.name}? It's removed for good and can't be undone."}
                    class="text-xs text-gray-400 hover:text-red-600"
                  >
                    Delete
                  </button>
                  <button
                    type="button"
                    phx-click="toggle"
                    phx-value-id={l.id}
                    title={if l.status == "done", do: "Undo", else: "Mark done"}
                    aria-label={if l.status == "done", do: "Undo", else: "Mark done"}
                    class={[
                      "w-8 h-8 rounded-full border-2 grid place-items-center",
                      l.status == "done" && "bg-green-600 border-green-600 text-white",
                      l.status != "done" &&
                        "border-gray-300 text-transparent hover:border-green-600 hover:text-green-600"
                    ]}
                  >
                    ✓
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp field_label("menu_url"), do: "Menu link"
  defp field_label(key), do: String.capitalize(key)

  defp ordinal(n) when rem(n, 100) in 11..13, do: "#{n}th"
  defp ordinal(n) when rem(n, 10) == 1, do: "#{n}st"
  defp ordinal(n) when rem(n, 10) == 2, do: "#{n}nd"
  defp ordinal(n) when rem(n, 10) == 3, do: "#{n}rd"
  defp ordinal(n), do: "#{n}th"

  defp format_time(dt), do: Calendar.strftime(dt, "%b %-d, %Y, %I:%M %p") <> " UTC"

  # "Source page" column. Store claims show the business, role and referral code (the address on
  # hover); seat claims the restaurant, zip and their own invite code; the waitlist the zip.
  defp source_detail(%{source: "restaurant_request", data: data}), do: "zip #{data["zip"]}"

  defp source_detail(%{source: "store_claim", data: data}),
    do: join_detail([data["business"], data["role"], data["ref"] && "ref #{data["ref"]}"])

  defp source_detail(%{source: "seat_claim", data: data}),
    do: join_detail([data["restaurant"], data["zip"], data["ref_code"] && "code #{data["ref_code"]}", seat_status(data)])

  defp source_detail(%{source: "driver_ref", data: data}),
    do: join_detail([data["ref_code"] && "code #{data["ref_code"]}", data["restaurant"], driver_link_status(data)])

  defp source_detail(%{source: "owner_waitlist", data: data}),
    do: join_detail([data["zip"] && "zip #{data["zip"]}", "waitlist"])

  defp source_detail(%{source: "manual"}), do: "added by hand"

  defp source_detail(%{data: data}), do: data["page"] || "—"

  # Udo.Leads.confirm_seat/3 and link_seat/2 set these.
  defp seat_status(%{"confirmed_at" => _, "user_id" => _}), do: "confirmed · linked ✓"
  defp seat_status(%{"confirmed_at" => _}), do: "confirmed · links when they log in"
  defp seat_status(_), do: nil

  defp join_detail(parts), do: parts |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  # Udo.Referrals.attach_driver_ref/1 stamps these once the person becomes a driver.
  defp driver_link_status(%{"linked" => true}), do: "linked ✓"
  defp driver_link_status(%{"unlinked_reason" => "pending_owner"}), do: "not linked: restaurant not confirmed yet"
  defp driver_link_status(%{"unlinked_reason" => "already_referred"}), do: "not linked: already referred by someone else"
  defp driver_link_status(%{"unlinked_reason" => "self_referral"}), do: "not linked: own restaurant"
  defp driver_link_status(_), do: "not a driver yet"
end
