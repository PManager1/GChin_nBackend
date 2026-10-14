defmodule UdoWeb.AdminLeadsLive do
  use UdoWeb, :live_view

  # /a/leads — people who asked us to get in touch (Udo.Leads): Talk to Jay call-back
  # requests and "Request a restaurant" (home page) so far. Call them (tap the phone), then
  # check them off. "Most requested restaurants" counts the restaurant requests.
  # Open leads first, newest first; done ones dimmed below. Filters live in the URL,
  # so /a/leads?kind=restaurant can be bookmarked.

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
       sources: Leads.sources()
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
    do: join_detail([data["restaurant"], data["zip"], data["ref_code"] && "code #{data["ref_code"]}"])

  defp source_detail(%{source: "driver_ref", data: data}),
    do: join_detail([data["ref_code"] && "code #{data["ref_code"]}", data["restaurant"], driver_link_status(data)])

  defp source_detail(%{source: "owner_waitlist", data: data}),
    do: join_detail([data["zip"] && "zip #{data["zip"]}", "waitlist"])

  defp source_detail(%{data: data}), do: data["page"] || "—"

  defp join_detail(parts), do: parts |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  # Udo.Referrals.attach_driver_ref/1 stamps these once the person becomes a driver.
  defp driver_link_status(%{"linked" => true}), do: "linked ✓"
  defp driver_link_status(%{"unlinked_reason" => "pending_owner"}), do: "not linked: restaurant not confirmed yet"
  defp driver_link_status(%{"unlinked_reason" => "already_referred"}), do: "not linked: already referred by someone else"
  defp driver_link_status(%{"unlinked_reason" => "self_referral"}), do: "not linked: own restaurant"
  defp driver_link_status(_), do: "not a driver yet"
end
