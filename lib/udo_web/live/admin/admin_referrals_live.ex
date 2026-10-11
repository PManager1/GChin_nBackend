defmodule UdoWeb.AdminReferralsLive do
  use UdoWeb, :live_view

  # /admin/refer          — search users, see codes and referral counts (:index)
  # /admin/refer/:user_id — one user: codes, who referred them, who they referred (:show)
  # All data and actions are in Udo.Referrals. Every action needs a note and is logged.

  alias Udo.Referrals

  on_mount {UdoWeb.AdminLive, :require_admin}

  @role_labels %{"restaurant" => "Restaurant", "driver" => "Driver", "customer" => "Customer"}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Referrals · Admin", action: nil, action_error: nil),
     layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{live_action: :show}} = socket) do
    {:noreply, socket |> assign(user_id: params["user_id"], action: nil, action_error: nil) |> load_detail()}
  end

  def handle_params(params, _uri, socket) do
    filters = Referrals.admin_filters(params)
    {rows, total} = Referrals.admin_list(filters)

    {:noreply,
     assign(socket,
       params: Map.take(params, ~w(q role has_referrals flagged_only from to sort)),
       filters: filters,
       rows: rows,
       total: total,
       pages: max(1, div(total + Referrals.per_page() - 1, Referrals.per_page())),
       stats: Referrals.admin_stats()
     )}
  end

  defp load_detail(socket) do
    case Referrals.admin_detail(socket.assigns.user_id) do
      {:ok, detail} ->
        assign(socket, detail: detail)

      {:error, :not_found} ->
        socket |> put_flash(:error, "User not found.") |> push_navigate(to: ~p"/admin/refer")
    end
  end

  # ---------------------------------------------------------------------------
  # List events: every filter change goes into the URL (refresh and Back work).
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("filter", params, socket) do
    params =
      socket.assigns.params
      |> Map.merge(Map.take(params, ~w(q role from to)))
      |> Map.put("has_referrals", to_string(params["has_referrals"] == "true"))
      |> Map.put("flagged_only", to_string(params["flagged_only"] == "true"))

    {:noreply, push_patch(socket, to: list_path(params, 1))}
  end

  def handle_event("sort", %{"by" => by}, socket) do
    {:noreply, push_patch(socket, to: list_path(Map.put(socket.assigns.params, "sort", by), 1))}
  end

  def handle_event("clear", _params, socket), do: {:noreply, push_patch(socket, to: ~p"/admin/refer")}

  # ---------------------------------------------------------------------------
  # Detail events: a button opens a small note form; submit runs the action.
  # ---------------------------------------------------------------------------

  def handle_event("open_action", %{"kind" => kind} = params, socket) do
    {:noreply, assign(socket, action: %{kind: kind, referral_id: params["referral_id"]}, action_error: nil)}
  end

  def handle_event("cancel_action", _params, socket),
    do: {:noreply, assign(socket, action: nil, action_error: nil)}

  def handle_event("submit_action", params, socket) do
    %{action: action, current_user: admin, user_id: user_id} = socket.assigns
    note = params["note"]

    result =
      case action.kind do
        "change_code" -> Referrals.admin_change_code(user_id, params["code"] || "", admin, note)
        "disable_code" -> Referrals.admin_set_disabled(user_id, true, admin, note)
        "enable_code" -> Referrals.admin_set_disabled(user_id, false, admin, note)
        kind when kind in ~w(flag reject reverse qualify note) ->
          Referrals.admin_referral_action(action.referral_id, String.to_existing_atom(kind), admin, note)

        _ ->
          {:error, :not_allowed_now}
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(action: nil, action_error: nil)
         |> put_flash(:info, "Done.")
         |> load_detail()}

      {:error, reason} ->
        {:noreply, assign(socket, action_error: Referrals.error_message(reason))}
    end
  end

  defp list_path(params, page) do
    # Short URLs: leave out empty filters, page 1 and the default sort.
    query =
      params
      |> Map.put("page", to_string(page))
      |> Enum.reject(fn {k, v} -> v in [nil, "", "false"] or {k, v} in [{"page", "1"}, {"sort", "joined"}] end)
      |> Map.new()

    ~p"/admin/refer?#{query}"
  end

  defp csv_path(params) do
    query = params |> Enum.reject(fn {_k, v} -> v in [nil, "", "false"] end) |> Map.new()
    ~p"/admin/refer/export.csv?#{query}"
  end

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(%{live_action: :show} = assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <.admin_header title="Referral details" subtitle={@detail.user.name} back={~p"/admin/refer"} />

      <% u = @detail.user %>
      <div class="bg-white border border-gray-200 rounded-xl p-5 mb-6">
        <div class="flex flex-wrap items-start justify-between gap-4">
          <div>
            <h2 class="text-lg font-bold text-gray-900">{u.name}</h2>
            <p class="text-sm text-gray-500">{role_label(u.role)} · joined {fmt_date(u.joined)}</p>
            <p class="text-sm text-gray-600 mt-1">{u.phone || "no phone"} · {u.email || "no email"}</p>
          </div>
          <div class="flex flex-wrap gap-2">
            <.action_button kind="change_code" label="Change code" />
            <.action_button :if={is_nil(u.disabled_at)} kind="disable_code" label="Disable code" danger />
            <.action_button :if={u.disabled_at} kind="enable_code" label="Enable code" />
          </div>
        </div>

        <div class="grid sm:grid-cols-3 gap-4 mt-5 text-sm">
          <div>
            <p class="text-gray-500 text-xs uppercase font-semibold">Active code</p>
            <p class="font-mono text-base font-bold text-gray-900">
              {u.code || "—"}
              <span :if={u.disabled_at} class="ml-2 text-xs font-sans font-semibold text-red-600 bg-red-50 px-2 py-0.5 rounded-full">
                disabled
              </span>
            </p>
          </div>
          <div>
            <p class="text-gray-500 text-xs uppercase font-semibold">Previous code</p>
            <p class="font-mono text-base text-gray-700">{u.previous_code || "—"}</p>
          </div>
          <div>
            <p class="text-gray-500 text-xs uppercase font-semibold">Share link</p>
            <p :if={u.code} class="font-mono text-gray-700 break-all">{Referrals.link(u.code)}</p>
          </div>
        </div>
      </div>

      <.action_form :if={@action && is_nil(@action.referral_id)} action={@action} error={@action_error} />

      <div class="bg-white border border-gray-200 rounded-xl p-5 mb-6">
        <h3 class="font-semibold text-gray-900 mb-3">Referred by</h3>
        <p :if={is_nil(@detail.referred_by)} class="text-sm text-gray-500">Nobody — signed up without a code.</p>
        <div :if={@detail.referred_by} class="text-sm flex flex-wrap items-center gap-3">
          <.link navigate={~p"/admin/refer/#{@detail.referred_by.referral.referrer_id}"} class="font-semibold text-orange-600 hover:underline">
            {@detail.referred_by.name}
          </.link>
          <span class="text-gray-500">on {fmt_date(@detail.referred_by.referral.referred_at)}</span>
          <.status_badge referral={@detail.referred_by.referral} />
        </div>
      </div>

      <div class="bg-white border border-gray-200 rounded-xl p-5">
        <h3 class="font-semibold text-gray-900 mb-3">People they referred ({length(@detail.referred)})</h3>
        <p :if={@detail.referred == []} class="text-sm text-gray-500">No one yet.</p>
        <div :if={@detail.referred != []} class="overflow-x-auto">
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-xs uppercase text-gray-500 border-b">
                <th class="py-2 pr-3">Name</th>
                <th class="py-2 pr-3">Role</th>
                <th class="py-2 pr-3">Status</th>
                <th class="py-2 pr-3">Source</th>
                <th class="py-2 pr-3">Referred</th>
                <th class="py-2 pr-3">Qualified</th>
                <th class="py-2">Actions</th>
              </tr>
            </thead>
            <tbody>
              <%= for %{referral: r, name: name} <- @detail.referred do %>
                <tr class="border-b border-gray-100 align-top">
                  <td class="py-2 pr-3">
                    <.link navigate={~p"/admin/refer/#{r.referred_id}"} class="text-orange-600 hover:underline">{name}</.link>
                    <p :if={r.note} class="text-xs text-gray-500 whitespace-pre-line mt-1">{r.note}</p>
                  </td>
                  <td class="py-2 pr-3">{role_label(to_string(r.referred_role))}</td>
                  <td class="py-2 pr-3"><.status_badge referral={r} /></td>
                  <td class="py-2 pr-3">{r.source}</td>
                  <td class="py-2 pr-3 whitespace-nowrap">{fmt_date(r.referred_at)}</td>
                  <td class="py-2 pr-3 whitespace-nowrap">{fmt_date(r.qualified_at)}</td>
                  <td class="py-2">
                    <div class="flex flex-wrap gap-1">
                      <.action_button :if={is_nil(r.flagged_at)} kind="flag" label="Flag" referral_id={r.id} small />
                      <.action_button :if={r.status == :pending} kind="qualify" label="Mark qualified" referral_id={r.id} small />
                      <.action_button :if={r.status == :pending} kind="reject" label="Reject" referral_id={r.id} small danger />
                      <.action_button :if={r.status == :qualified} kind="reverse" label="Reverse" referral_id={r.id} small danger />
                      <.action_button kind="note" label="Note" referral_id={r.id} small />
                    </div>
                    <.action_form
                      :if={@action && @action.referral_id == to_string(r.id)}
                      action={@action}
                      error={@action_error}
                    />
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
      </div>

      <footer class="text-center text-xs text-gray-400 py-6 mt-8 border-t border-gray-100">
        {Udo.SiteVariables.company_name()} Admin · Referrals
      </footer>
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto">
      <.admin_header title="Referrals" subtitle="Referral codes, who referred whom, and when" back={~p"/admin"} />

      <%!-- Stats strip --%>
      <div class="flex flex-wrap gap-3 mb-6">
        <div class="bg-white border border-gray-200 rounded-xl px-4 py-3">
          <p class="text-xs uppercase text-gray-500 font-semibold">Total referrals</p>
          <p class="text-2xl font-bold text-gray-900">{@stats.total}</p>
        </div>
        <div class="bg-white border border-gray-200 rounded-xl px-4 py-3">
          <p class="text-xs uppercase text-gray-500 font-semibold">Qualified</p>
          <p class="text-2xl font-bold text-gray-900">{@stats.qualified} <span class="text-sm text-gray-500">({@stats.rate}%)</span></p>
        </div>
        <div class="bg-white border border-gray-200 rounded-xl px-4 py-3 flex-1 min-w-[16rem]">
          <p class="text-xs uppercase text-gray-500 font-semibold mb-1">By role pair</p>
          <p :if={@stats.pairs == %{}} class="text-sm text-gray-500">No referrals yet.</p>
          <div class="flex flex-wrap gap-2">
            <span
              :for={{{from, to}, n} <- Enum.sort_by(@stats.pairs, fn {_, n} -> -n end)}
              class="text-xs bg-orange-50 text-orange-700 rounded-full px-2 py-1 font-medium"
            >
              {role_label(from)} → {role_label(to)}: {n}
            </span>
          </div>
        </div>
      </div>

      <%!-- Search + filters --%>
      <form phx-change="filter" phx-submit="filter" class="bg-white border border-gray-200 rounded-xl p-4 mb-4 flex flex-wrap items-end gap-3">
        <div class="flex-1 min-w-[14rem]">
          <label class="text-xs text-gray-500 font-semibold">Search</label>
          <input
            type="text"
            name="q"
            value={@filters.q}
            phx-debounce="300"
            autocomplete="off"
            placeholder="Name, email, phone or code..."
            class="w-full px-3 py-2 border border-gray-300 rounded-lg text-sm focus:outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100"
          />
        </div>
        <div>
          <label class="text-xs text-gray-500 font-semibold">Role</label>
          <select name="role" class="block px-3 py-2 border border-gray-300 rounded-lg text-sm">
            <option value="">All</option>
            <option :for={r <- Referrals.admin_roles()} value={r} selected={@filters.role == r}>{role_label(r)}</option>
          </select>
        </div>
        <div>
          <label class="text-xs text-gray-500 font-semibold">Referred from</label>
          <input type="date" name="from" value={@filters.from} class="block px-3 py-2 border border-gray-300 rounded-lg text-sm" />
        </div>
        <div>
          <label class="text-xs text-gray-500 font-semibold">to</label>
          <input type="date" name="to" value={@filters.to} class="block px-3 py-2 border border-gray-300 rounded-lg text-sm" />
        </div>
        <label class="flex items-center gap-2 text-sm py-2">
          <input type="checkbox" name="has_referrals" value="true" checked={@filters.has_referrals} /> Has referrals
        </label>
        <label class="flex items-center gap-2 text-sm py-2">
          <input type="checkbox" name="flagged_only" value="true" checked={@filters.flagged_only} /> Flagged only
        </label>
        <button type="button" phx-click="clear" class="text-sm text-gray-500 hover:text-gray-700 py-2">Clear</button>
        <a
          href={csv_path(@params)}
          class="bg-orange-500 hover:bg-orange-600 text-white px-4 py-2 rounded-lg text-sm font-medium"
        >
          Export CSV
        </a>
      </form>

      <div class="flex items-center justify-between mb-2 text-sm text-gray-600">
        <span>{@total} users</span>
        <span>
          Sort:
          <button phx-click="sort" phx-value-by="joined" class={sort_class(@filters.sort == :joined)}>Newest</button>
          <button phx-click="sort" phx-value-by="qualified" class={sort_class(@filters.sort == :qualified)}>Most qualified</button>
        </span>
      </div>

      <div class="bg-white border border-gray-200 rounded-xl overflow-x-auto">
        <table class="w-full text-sm">
          <thead>
            <tr class="text-left text-xs uppercase text-gray-500 border-b bg-gray-50">
              <th class="py-2 px-3">Name</th>
              <th class="py-2 px-3">Role</th>
              <th class="py-2 px-3">Code</th>
              <th class="py-2 px-3 text-right">Pending</th>
              <th class="py-2 px-3 text-right">Qualified</th>
              <th class="py-2 px-3 text-right">Rejected</th>
              <th class="py-2 px-3 text-right">Total</th>
              <th class="py-2 px-3">Joined</th>
              <th class="py-2 px-3">Referred by</th>
              <th class="py-2 px-3">Date referred</th>
            </tr>
          </thead>
          <tbody>
            <tr :if={@rows == []}>
              <td colspan="10" class="py-10 text-center text-gray-500">No users found.</td>
            </tr>
            <tr :for={row <- @rows} class="border-b border-gray-100 hover:bg-orange-50/40">
              <td class="py-2 px-3">
                <.link navigate={~p"/admin/refer/#{row.id}"} class="font-medium text-orange-600 hover:underline">{row.name}</.link>
              </td>
              <td class="py-2 px-3">{role_label(row.role)}</td>
              <td class="py-2 px-3 font-mono">
                {row.code || "—"}
                <span :if={row.disabled} class="text-xs text-red-600 font-sans">(off)</span>
              </td>
              <td class="py-2 px-3 text-right">{row.pending}</td>
              <td class="py-2 px-3 text-right font-semibold">{row.qualified}</td>
              <td class="py-2 px-3 text-right">{row.rejected}</td>
              <td class="py-2 px-3 text-right">{row.total}</td>
              <td class="py-2 px-3 whitespace-nowrap">{fmt_date(row.joined)}</td>
              <td class="py-2 px-3">
                <.link :if={row.referred_by_id} navigate={~p"/admin/refer/#{row.referred_by_id}"} class="hover:underline">
                  {row.referred_by_name}
                </.link>
                <span :if={is_nil(row.referred_by_id)} class="text-gray-400">—</span>
              </td>
              <td class="py-2 px-3 whitespace-nowrap">{fmt_date(row.referred_at)}</td>
            </tr>
          </tbody>
        </table>
      </div>

      <div :if={@pages > 1} class="flex flex-wrap justify-center gap-1 mt-4">
        <.link
          :for={n <- page_numbers(@filters.page, @pages)}
          patch={list_path(@params, n)}
          class={[
            "px-3 py-1 rounded-lg text-sm border",
            if(n == @filters.page, do: "bg-orange-500 text-white border-orange-500", else: "border-gray-300 text-gray-700 hover:bg-gray-50")
          ]}
        >
          {n}
        </.link>
      </div>

      <footer class="text-center text-xs text-gray-400 py-6 mt-8 border-t border-gray-100">
        {Udo.SiteVariables.company_name()} Admin · Referrals
      </footer>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Small components
  # ---------------------------------------------------------------------------

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :string, required: true

  defp admin_header(assigns) do
    ~H"""
    <div class="flex items-center gap-4 mb-6">
      <.link navigate={@back} class="text-gray-400 hover:text-gray-600 transition">
        <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
        </svg>
      </.link>
      <div>
        <h1 class="text-xl font-bold text-gray-900">{@title}</h1>
        <p :if={@subtitle} class="text-sm text-gray-500">{@subtitle}</p>
      </div>
    </div>
    """
  end

  attr :kind, :string, required: true
  attr :label, :string, required: true
  attr :referral_id, :any, default: nil
  attr :small, :boolean, default: false
  attr :danger, :boolean, default: false

  defp action_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="open_action"
      phx-value-kind={@kind}
      phx-value-referral_id={@referral_id}
      class={[
        "rounded-lg font-medium border transition",
        if(@small, do: "px-2 py-0.5 text-xs", else: "px-3 py-1.5 text-sm"),
        if(@danger,
          do: "border-red-200 text-red-600 hover:bg-red-50",
          else: "border-gray-300 text-gray-700 hover:bg-gray-50"
        )
      ]}
    >
      {@label}
    </button>
    """
  end

  attr :action, :map, required: true
  attr :error, :string, default: nil

  defp action_form(assigns) do
    ~H"""
    <form phx-submit="submit_action" class="bg-orange-50 border border-orange-200 rounded-xl p-4 my-3 space-y-2">
      <p class="text-sm font-semibold text-gray-800">{action_title(@action.kind)}</p>
      <input
        :if={@action.kind == "change_code"}
        type="text"
        name="code"
        placeholder="New code, e.g. JOES-PIZZA"
        autocomplete="off"
        class="w-full px-3 py-2 border border-gray-300 rounded-lg text-sm font-mono uppercase"
      />
      <textarea
        name="note"
        rows="2"
        placeholder="Note (required): why are you doing this?"
        class="w-full px-3 py-2 border border-gray-300 rounded-lg text-sm"
      ></textarea>
      <p :if={@error} class="text-sm text-red-600">{@error}</p>
      <div class="flex gap-2">
        <button type="submit" class="bg-orange-500 hover:bg-orange-600 text-white px-4 py-1.5 rounded-lg text-sm font-medium">
          Save
        </button>
        <button type="button" phx-click="cancel_action" class="px-4 py-1.5 rounded-lg text-sm border border-gray-300">
          Cancel
        </button>
      </div>
    </form>
    """
  end

  attr :referral, :map, required: true

  defp status_badge(assigns) do
    ~H"""
    <span class={[
      "text-xs font-semibold px-2 py-0.5 rounded-full",
      case @referral.status do
        :qualified -> "bg-green-50 text-green-700"
        :rejected -> "bg-red-50 text-red-700"
        _ -> "bg-gray-100 text-gray-700"
      end
    ]}>
      {@referral.status}
    </span>
    <span :if={@referral.flagged_at} class="text-xs font-semibold px-2 py-0.5 rounded-full bg-yellow-50 text-yellow-700">
      flagged
    </span>
    """
  end

  defp action_title("change_code"), do: "Change this user's code"
  defp action_title("disable_code"), do: "Disable this code (the link stops giving credit)"
  defp action_title("enable_code"), do: "Turn this code back on"
  defp action_title("flag"), do: "Flag this referral for review"
  defp action_title("qualify"), do: "Mark this referral as qualified"
  defp action_title("reject"), do: "Reject this referral"
  defp action_title("reverse"), do: "Reverse this qualified referral (it becomes rejected)"
  defp action_title("note"), do: "Add a note"
  defp action_title(_), do: "Action"

  defp role_label(role), do: Map.get(@role_labels, role, role)

  defp fmt_date(nil), do: "—"
  defp fmt_date(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %-d, %Y")
  defp fmt_date(%NaiveDateTime{} = dt), do: Calendar.strftime(dt, "%b %-d, %Y")

  defp sort_class(true), do: "ml-2 font-semibold text-orange-600"
  defp sort_class(false), do: "ml-2 text-gray-500 hover:text-gray-700"

  # Up to 7 page links around the current page.
  defp page_numbers(page, pages) do
    first = max(1, min(page - 3, pages - 6))
    Enum.to_list(first..min(pages, first + 6))
  end
end
