defmodule UdoWeb.AdminLeadsLive do
  use UdoWeb, :live_view

  # /a/leads — people who asked us to get in touch (Udo.Leads): Talk to Jay call-back
  # requests and "Request a restaurant" (home page) so far. Call them (tap the phone), then
  # check them off. "Most requested restaurants" counts the restaurant requests.
  # Open leads first, newest first; done ones dimmed below. Filters live in the URL,
  # so /a/leads?kind=restaurant can be bookmarked.
  # Restaurant owners (Udo.Brands): "Waiting for approval" lists owners who finished setup on
  # /merchant, newest first. "Approve" (after the call) saves city and state, can change their
  # code, and can attach them to a brand that already exists instead. "Approved restaurants"
  # has the Go live switch (the owner's location only) and "Change owner".
  # "Add lead" adds one by hand (source "manual"); "Edit" fixes name, phone, email, kind, note,
  # city and the other details its source has (Leads.edit_fields/1).

  alias Udo.{Brands, Leads}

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
       approving: nil,
       approve_error: nil,
       similar: [],
       changing_owner: nil,
       owner_error: nil,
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
      waiting: Brands.owner_brands(:waiting),
      owners: Brands.owner_brands(:approved),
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

  # ---- Restaurant owners ----

  def handle_event("approve_open", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.waiting, &(&1.brand.id == id)) do
      nil ->
        {:noreply, socket |> load() |> put_flash(:error, "That restaurant isn't waiting anymore.")}

      row ->
        zip = row.location && row.location.zip_code
        similar = Brands.similar_brands(row.brand.name, zip, row.brand.id)
        {:noreply, assign(socket, approving: row, similar: similar, approve_error: nil)}
    end
  end

  def handle_event("approve_cancel", _params, socket),
    do: {:noreply, assign(socket, approving: nil, similar: [], approve_error: nil)}

  def handle_event("approve", params, socket) do
    admin_only(socket, fn admin ->
      attach_to = params["attach_to"] || ""

      opts = [
        attach_to: attach_to,
        location: params["location_" <> attach_to],
        code: params["code"],
        city: params["city"],
        state: params["state"]
      ]

      case Brands.approve_owner_brand(socket.assigns.approving.brand.id, admin, opts) do
        {:ok, brand} ->
          socket
          |> assign(approving: nil, similar: [])
          |> load()
          |> put_flash(:info, "#{brand.name} approved. Turn it on with Go live when the menu is in.")

        {:error, :invalid, message} ->
          assign(socket, approve_error: message)
      end
    end)
  end

  def handle_event("go_live", %{"id" => id, "live" => live}, socket) do
    admin_only(socket, fn _admin ->
      case Brands.go_live(id, live == "true") do
        {:ok, %{is_active: true}} when live == "true" -> socket |> load() |> put_flash(:info, "Live. Customers can order now.")
        {:ok, _} -> socket |> load() |> put_flash(:info, "Turned off.")
        {:error, :invalid, message} -> put_flash(socket, :error, message)
      end
    end)
  end

  def handle_event("owner_open", %{"id" => id}, socket) do
    row = Enum.find(socket.assigns.owners, &(&1.brand.id == id))
    {:noreply, assign(socket, changing_owner: row, owner_error: nil)}
  end

  def handle_event("owner_cancel", _params, socket),
    do: {:noreply, assign(socket, changing_owner: nil, owner_error: nil)}

  def handle_event("change_owner", %{"phone" => phone}, socket) do
    admin_only(socket, fn admin ->
      case Brands.change_brand_owner(socket.assigns.changing_owner.brand.id, phone, admin) do
        {:ok, _brand} -> socket |> assign(changing_owner: nil) |> load() |> put_flash(:info, "Owner changed. The code moved with it.")
        {:error, :invalid, message} -> assign(socket, owner_error: message)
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

      <div :if={@waiting != []} id="owners-waiting" class="mb-6 bg-white rounded-xl border-2 border-orange-300 overflow-hidden">
        <h2 class="px-4 pt-4 text-sm font-semibold uppercase tracking-wide text-orange-700">Waiting for approval · {length(@waiting)}</h2>
        <p class="px-4 text-xs text-gray-500">Owners who finished setup on /merchant. Newest first. Call them, then approve.</p>
        <ul class="mt-2 divide-y divide-gray-100">
          <li :for={r <- @waiting} id={"waiting-#{r.brand.id}"} class="px-4 py-3 flex flex-wrap items-start justify-between gap-3">
            <div class="min-w-0 text-sm">
              <div class="font-semibold text-gray-900">
                {r.brand.name}
                <span :if={menu_url(r)} class="ml-1 text-xs font-semibold text-green-700 bg-green-50 px-2 py-0.5 rounded-full">Menu received</span>
              </div>
              <div class="text-gray-700">
                {r.lead && r.lead.name}{r.lead && r.lead.data["role"] && " · #{r.lead.data["role"]}"}
                <a :if={r.lead && r.lead.phone} href={"tel:+1" <> r.lead.phone} class="ml-1 text-orange-600 font-semibold hover:underline">{Leads.format_phone(r.lead.phone)}</a>
              </div>
              <div class="text-xs text-gray-500">{Brands.location_address(r.location)}</div>
              <div class="text-xs text-gray-500">
                {join_detail([r.lead && r.lead.data["page"], r.lead && r.lead.data["ref"] && "ref #{r.lead.data["ref"]}", "claimed #{format_time(r.brand.inserted_at)}"])}
              </div>
              <a :if={menu_url(r)} href={menu_url(r)} target="_blank" rel="noopener" class="text-xs text-orange-600 underline break-all">{menu_url(r)}</a>
              <div :if={r.referral_problem == "already_referred"} class="text-xs font-semibold text-amber-700">Referral won't be recorded: already referred</div>
            </div>
            <button type="button" phx-click="approve_open" phx-value-id={r.brand.id} data-role="approve" class="px-3 py-1.5 rounded-lg text-xs font-semibold bg-orange-500 text-white hover:bg-orange-600 whitespace-nowrap">Approve</button>
          </li>
        </ul>
      </div>

      <div :if={@owners != []} id="owners-approved" class="mb-6 bg-white rounded-xl border border-gray-200 overflow-hidden">
        <h2 class="px-4 pt-4 text-sm font-semibold uppercase tracking-wide text-gray-500">Approved restaurants</h2>
        <p class="px-4 text-xs text-gray-500">Add the menu on the Brands page of the back office (/admin/brands), then Go live. Only the owner's location changes.</p>
        <ul class="mt-2 divide-y divide-gray-100">
          <li :for={r <- @owners} id={"owner-#{r.brand.id}"} class="px-4 py-3 flex flex-wrap items-start justify-between gap-3">
            <div class="min-w-0 text-sm">
              <div class="font-semibold text-gray-900">
                {r.brand.name}
                <span class={["ml-1 text-xs font-semibold px-2 py-0.5 rounded-full", if(r.state == :live, do: "text-white bg-green-600", else: "text-gray-600 bg-gray-100")]}>{if r.state == :live, do: "Live", else: "Not live"}</span>
                <span :if={menu_url(r)} class="ml-1 text-xs font-semibold text-green-700 bg-green-50 px-2 py-0.5 rounded-full">Menu received</span>
              </div>
              <div class="text-gray-700">
                {r.owner && display_owner(r)}
                <span :if={r.owner} class="ml-1 font-mono text-xs text-gray-500">code {r.owner.referral_code}</span>
              </div>
              <div class="text-xs text-gray-500">{Brands.location_address(r.location)}</div>
              <div :if={r.location && is_nil(r.location.latitude)} class="text-xs font-semibold text-red-600">No map point</div>
            </div>
            <div class="flex items-center gap-2">
              <button type="button" phx-click="go_live" phx-value-id={r.brand.id} phx-value-live={to_string(r.state != :live)} data-role="go-live" data-confirm={if r.state == :live, do: "Turn #{r.brand.name} off? Customers can't order until you turn it on again."} class={["px-3 py-1.5 rounded-lg text-xs font-semibold whitespace-nowrap", if(r.state == :live, do: "border border-gray-300 text-gray-600 hover:bg-gray-50", else: "bg-green-600 text-white hover:bg-green-700")]}>{if r.state == :live, do: "Turn off", else: "Go live"}</button>
              <button type="button" phx-click="owner_open" phx-value-id={r.brand.id} data-role="change-owner" class="text-xs text-gray-500 hover:text-gray-900 whitespace-nowrap">Change owner</button>
            </div>
          </li>
        </ul>
      </div>

      <.leads_table id="leads-open" leads={@open} repeats={@repeats} empty="No open leads." />

      <div :if={@done != []} class="mt-8 opacity-60">
        <h2 class="text-sm font-semibold uppercase tracking-wide text-gray-500 mb-2">Done</h2>
        <.leads_table id="leads-done" leads={@done} repeats={@repeats} empty="" />
      </div>

      <div
        :if={@approving}
        id="approve-owner"
        class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
        phx-window-keydown="approve_cancel"
        phx-key="escape"
      >
        <form
          id="approve-form"
          phx-submit="approve"
          class="w-full max-w-lg max-h-[90vh] overflow-y-auto rounded-2xl bg-white p-6 shadow-xl"
          role="dialog"
          aria-modal="true"
          aria-labelledby="approve-title"
        >
          <h2 id="approve-title" class="text-lg font-bold text-gray-900">Approve {@approving.brand.name}</h2>
          <p class="mt-1 text-sm text-gray-600">
            {@approving.lead && @approving.lead.name}{@approving.lead && @approving.lead.data["role"] && " (#{@approving.lead.data["role"]})"} · {Brands.location_address(@approving.location)}
          </p>
          <p :if={@approving.referral_problem == "already_referred"} class="mt-1 text-xs font-semibold text-amber-700">Referral won't be recorded: already referred</p>

          <div class="mt-4 grid grid-cols-[1fr_5rem] gap-3">
            <div>
              <label class="block text-sm font-semibold text-gray-700" for="approve-city">City</label>
              <input id="approve-city" name="city" required maxlength="60" value={(@approving.location && @approving.location.city) || Leads.city_for_zip(zip_of(@approving))} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
            </div>
            <div>
              <label class="block text-sm font-semibold text-gray-700" for="approve-state">State</label>
              <input id="approve-state" name="state" required maxlength="2" value={(@approving.location && @approving.location.state) || Leads.state_for_zip(zip_of(@approving))} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm uppercase" />
            </div>
          </div>

          <label class="mt-3 block text-sm font-semibold text-gray-700" for="approve-code">Their code</label>
          <input id="approve-code" name="code" required maxlength="30" value={@approving.owner && @approving.owner.referral_code} class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm font-mono uppercase" />
          <p class="mt-1 text-xs text-gray-500">The owner picked this. It goes on their printed cards, so check it now.</p>

          <fieldset class="mt-5">
            <legend class="text-sm font-semibold text-gray-700">Brand</legend>
            <label class="mt-2 flex items-start gap-2 rounded-lg border border-gray-200 p-3 text-sm">
              <input type="radio" name="attach_to" value="" checked class="mt-1" />
              <span><strong>Approve as new brand</strong> <span class="text-gray-500">({@approving.brand.name})</span></span>
            </label>
            <p :if={@similar != []} class="mt-3 text-xs font-semibold uppercase tracking-wide text-gray-500">Similar brands already in the system</p>
            <div :for={m <- @similar} id={"similar-#{m.brand.id}"} class="mt-2 rounded-lg border border-gray-200 p-3 text-sm">
              <label class="flex items-start gap-2">
                <input type="radio" name="attach_to" value={m.brand.id} disabled={m.brand.owner_user_id not in [nil, @approving.brand.owner_user_id]} class="mt-1" />
                <span>
                  <strong>Attach owner to {m.brand.name}</strong>
                  <span class="text-gray-500">· {m.brand.brand_type} · {if m.locations == 0, do: "no location", else: "#{m.locations} location(s)"}</span>
                  <span :if={m.brand.is_active} class="block text-xs font-semibold text-amber-700">This brand is already live</span>
                  <span :if={m.brand.owner_user_id not in [nil, @approving.brand.owner_user_id]} class="block text-xs font-semibold text-red-600">Already has another owner</span>
                </span>
              </label>
              <div :if={m.location} class="mt-2 grid sm:grid-cols-2 gap-2 text-xs">
                <label class="flex items-start gap-2 rounded border border-gray-200 p-2">
                  <input type="radio" name={"location_" <> m.brand.id} value="keep" checked class="mt-0.5" />
                  <span><strong>Keep existing</strong><br />{Brands.location_address(m.location)}</span>
                </label>
                <label class="flex items-start gap-2 rounded border border-gray-200 p-2">
                  <input type="radio" name={"location_" <> m.brand.id} value="owner" class="mt-0.5" />
                  <span>
                    <strong>Use owner's address</strong><br />{Brands.location_address(@approving.location)}
                    <span :if={m.location.is_active} class="block mt-1 font-semibold text-amber-700">Customers and drivers see the new address right away. Only pick this after you've confirmed it on the call.</span>
                  </span>
                </label>
              </div>
            </div>
          </fieldset>

          <p :if={@approve_error} id="approve-error" class="mt-3 text-sm font-semibold text-red-600">{@approve_error}</p>
          <div class="mt-5 flex gap-2">
            <button class="flex-1 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700" phx-disable-with="Approving…">Approve</button>
            <button type="button" phx-click="approve_cancel" class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100">Cancel</button>
          </div>
        </form>
      </div>

      <div
        :if={@changing_owner}
        id="change-owner"
        class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
        phx-window-keydown="owner_cancel"
        phx-key="escape"
      >
        <form id="change-owner-form" phx-submit="change_owner" class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl" role="dialog" aria-modal="true" aria-labelledby="change-owner-title">
          <h2 id="change-owner-title" class="text-lg font-bold text-gray-900">Change owner of {@changing_owner.brand.name}</h2>
          <p class="mt-1 text-sm text-gray-600">Now: {display_owner(@changing_owner)}. The new owner needs to have logged in once.</p>
          <label class="mt-4 block text-sm font-semibold text-gray-700" for="new-owner-phone">New owner's phone</label>
          <input id="new-owner-phone" name="phone" type="tel" data-phone required placeholder="202-555-0147" class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm" />
          <p class="mt-2 text-xs text-gray-500">
            The printed cards' code ({@changing_owner.owner && @changing_owner.owner.referral_code}) moves to the new owner. Past referrals stay with the old one.
          </p>
          <p :if={@owner_error} id="owner-error" class="mt-3 text-sm font-semibold text-red-600">{@owner_error}</p>
          <div class="mt-5 flex gap-2">
            <button class="flex-1 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700" phx-disable-with="Changing…">Change owner</button>
            <button type="button" phx-click="owner_cancel" class="flex-1 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100">Cancel</button>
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

  # "Source page" column. Store claims (old /claimstore) show the business, role and referral
  # code (the address on hover); restaurant claims the restaurant, zip, role, page, who sent
  # them and how far setup got; the waitlist the zip.
  defp source_detail(%{source: "restaurant_request", data: data}), do: "zip #{data["zip"]}"

  defp source_detail(%{source: "store_claim", data: data}),
    do: join_detail([data["business"], data["role"], data["ref"] && "ref #{data["ref"]}"])

  defp source_detail(%{source: "seat_claim", data: data}),
    do: join_detail([data["restaurant"], data["zip"], data["role"], data["page"], data["ref"] && "ref #{data["ref"]}", seat_status(data)])

  defp source_detail(%{source: "driver_ref", data: data}),
    do: join_detail([data["ref_code"] && "code #{data["ref_code"]}", data["restaurant"], driver_link_status(data)])

  defp source_detail(%{source: "owner_waitlist", data: data}),
    do: join_detail([data["zip"] && "zip #{data["zip"]}", "waitlist"])

  defp source_detail(%{source: "manual"}), do: "added by hand"

  defp source_detail(%{data: data}), do: data["page"] || "—"

  # How far the owner got on /merchant (Udo.Brands.create_owner_brand/3 sets setup_done_at).
  defp seat_status(%{"setup_done_at" => _}), do: "setup done ✓"
  defp seat_status(%{"phone_verified_at" => _}), do: "logged in, setup not finished"
  defp seat_status(_), do: "setup not started"

  defp menu_url(%{lead: %Udo.Lead{data: data}}), do: data["menu_url"]
  defp menu_url(_row), do: nil

  defp zip_of(%{location: %{zip_code: zip}}), do: zip
  defp zip_of(_row), do: nil

  defp display_owner(%{lead: %Udo.Lead{name: name}, owner: %{phone: phone}}), do: "#{name} · #{phone}"
  defp display_owner(%{owner: %{phone: phone}}), do: phone
  defp display_owner(_row), do: "—"

  defp join_detail(parts), do: parts |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  # Udo.Referrals.attach_driver_ref/1 stamps these once the person becomes a driver.
  defp driver_link_status(%{"linked" => true}), do: "linked ✓"
  defp driver_link_status(%{"unlinked_reason" => "pending_owner"}), do: "not linked: no one has this code yet"
  defp driver_link_status(%{"unlinked_reason" => "already_referred"}), do: "not linked: already referred by someone else"
  defp driver_link_status(%{"unlinked_reason" => "self_referral"}), do: "not linked: own restaurant"
  defp driver_link_status(_), do: "not a driver yet"
end
