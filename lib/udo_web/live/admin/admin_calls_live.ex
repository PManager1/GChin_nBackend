defmodule UdoWeb.AdminCallsLive do
  use UdoWeb, :live_view

  # /a/calls: the restaurant call log (Udo.Calls). One row per restaurant. Every quick button
  # (priority, tag, follow-up preset) saves on one click. Status is changed only in the Edit
  # modal or the "Log call" form, so rows stay short. "Log call" counts a call
  # and adds a comment in one save. Two tabs: All calls (filters and sort in the URL; every
  # status and priority stays listed, only Delete hides a row) and Follow-ups (Overdue, Today, Upcoming).
  # Under 640px each row is a card (tap-to-call phone up top, big buttons), since Jay calls
  # from his phone. Times show in New York time; they are stored in UTC.

  alias Udo.{Call, Calls}

  on_mount {UdoWeb.AdminLive, :require_admin}

  @filter_keys ~w(status priority tag city q deleted)

  @status_colors %{
    "new" => "bg-blue-50 text-blue-700",
    "no_answer" => "bg-gray-100 text-gray-700",
    "left_voicemail" => "bg-gray-100 text-gray-700",
    "follow_up" => "bg-amber-50 text-amber-800",
    "interested" => "bg-green-50 text-green-700",
    "not_interested" => "bg-red-50 text-red-700",
    "signed_up" => "bg-green-600 text-white",
    "wrong_number" => "bg-red-50 text-red-700",
    "do_not_call" => "bg-red-600 text-white"
  }

  @priority_colors %{
    "high" => "bg-red-50 text-red-700",
    "medium" => "bg-amber-50 text-amber-800",
    "low" => "bg-gray-100 text-gray-600"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Calls · Admin",
       picker: nil,
       logging: nil,
       tags_for: nil,
       expanded: MapSet.new(),
       form: nil,
       form_params: %{},
       form_error: nil,
       dups: [],
       undo: nil
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    sort = if params["sort"] in Calls.sorts(), do: params["sort"], else: Calls.default_sort()

    dir =
      case params["dir"] do
        "asc" -> :asc
        "desc" -> :desc
        _ -> Calls.default_dir(sort)
      end

    page =
      case Integer.parse(params["page"] || "") do
        {n, ""} when n > 0 -> n
        _ -> 1
      end

    {:noreply,
     socket
     |> assign(
       params: Map.take(params, @filter_keys ++ ~w(tab sort dir)),
       tab: if(params["tab"] == "follow-ups", do: :follow_ups, else: :all),
       filters: Map.take(params, @filter_keys),
       sort: sort,
       dir: dir,
       page: page
     )
     |> load()}
  end

  # Reloads the rows. Any action after a delete hides the Undo toast (delete sets it again).
  defp load(socket) do
    now = DateTime.utc_now()
    %{tab: tab, filters: filters, sort: sort, dir: dir, page: page} = socket.assigns

    {rows, total} =
      if tab == :all, do: Calls.list(filters, {sort, dir}, page: page), else: {[], 0}

    assign(socket,
      rows: rows,
      total: total,
      groups: if(tab == :follow_ups, do: Calls.due_follow_ups(now)),
      fu_count: Calls.follow_up_count(now),
      now: now,
      undo: nil
    )
  end

  # ---------------------------------------------------------------------------
  # Filters, sort, tabs
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("filter", params, socket) do
    p =
      socket.assigns.params
      |> Map.merge(Map.take(params, ~w(status priority tag city q sort)))
      |> Map.put("deleted", if(params["deleted"] == "1", do: "1", else: ""))

    # A new sort from the menu starts in its usual direction.
    p = if p["sort"] != socket.assigns.sort, do: Map.delete(p, "dir"), else: p
    {:noreply, push_patch(socket, to: list_path(p, 1))}
  end

  # The search bar sits above the tabs; results show in All calls, so a search from
  # Follow-ups switches tabs.
  def handle_event("search", %{"q" => q}, socket) do
    p = socket.assigns.params |> Map.put("q", String.trim(q)) |> Map.delete("tab")
    {:noreply, push_patch(socket, to: list_path(p, 1))}
  end

  def handle_event("sort", %{"by" => by}, socket) do
    %{sort: sort, dir: dir, params: params} = socket.assigns
    dir = if by == sort, do: flip(dir), else: Calls.default_dir(by)
    p = params |> Map.put("sort", by) |> Map.put("dir", to_string(dir))
    {:noreply, push_patch(socket, to: list_path(p, 1))}
  end

  # ---------------------------------------------------------------------------
  # Quick actions (one click, saves right away)
  # ---------------------------------------------------------------------------

  def handle_event("priority", %{"id" => id, "priority" => priority}, socket) do
    with_call(socket, id, fn call, _admin ->
      saved(socket, Calls.update(call, %{"priority" => priority}), "Priority set to #{priority}.")
    end)
  end

  # Tags: a row shows only the picked ones; tapping them opens a modal with every tag.
  def handle_event("open_tags", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin -> assign(socket, tags_for: call) end)
  end

  def handle_event("close_tags", _params, socket), do: {:noreply, assign(socket, tags_for: nil)}

  def handle_event("save_tags", %{"call_id" => id} = params, socket) do
    with_call(socket, id, fn call, _admin ->
      tags = Enum.reject(params["tags"] || [], &(&1 == ""))

      socket
      |> assign(tags_for: nil)
      |> saved(Calls.update(call, %{"tags" => tags}), "Tags saved.")
    end)
  end

  # The follow-up picker on any open status ("+ Follow-up" or the date).
  def handle_event("open_picker", %{"id" => id, "status" => status}, socket),
    do: {:noreply, assign(socket, picker: %{id: id, status: status}, logging: nil)}

  def handle_event("close_picker", _params, socket), do: {:noreply, assign(socket, picker: nil)}

  def handle_event("preset", %{"id" => id, "status" => status, "preset" => preset}, socket) do
    with_call(socket, id, fn call, _admin ->
      at = Calls.preset(preset)

      saved(
        socket,
        Calls.update(call, %{"status" => status, "follow_up_at" => at}),
        "Follow-up set for #{fmt_ny(at)}."
      )
    end)
  end

  def handle_event(
        "custom_follow_up",
        %{"call_id" => id, "status" => status, "at" => local},
        socket
      ) do
    case Calls.ny_local_to_utc(local) do
      nil ->
        {:noreply, put_flash(socket, :error, "Pick a date and time.")}

      at ->
        with_call(socket, id, fn call, _admin ->
          saved(
            socket,
            Calls.update(call, %{"status" => status, "follow_up_at" => at}),
            "Follow-up set for #{fmt_ny(at)}."
          )
        end)
    end
  end

  def handle_event("clear_follow_up", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin ->
      saved(socket, Calls.update(call, %{"follow_up_at" => nil}), "Follow-up removed.")
    end)
  end

  # "Log call": status, follow-up and comment, saved with Calls.log_call/3.
  def handle_event("open_log", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin ->
      assign(socket, logging: %{id: call.id, status: call.status}, picker: nil)
    end)
  end

  def handle_event("log_change", %{"status" => status}, socket),
    do: {:noreply, update(socket, :logging, &(&1 && %{&1 | status: status}))}

  def handle_event("close_log", _params, socket), do: {:noreply, assign(socket, logging: nil)}

  def handle_event("log_call", %{"call_id" => id} = params, socket) do
    with_call(socket, id, fn call, admin ->
      attrs = %{
        "status" => params["status"],
        "follow_up_at" => follow_up_from(params),
        "comment" => params["comment"]
      }

      saved(
        socket,
        Calls.log_call(call, attrs, admin),
        "Call logged for #{call.restaurant_name}."
      )
    end)
  end

  def handle_event("toggle_expand", %{"id" => id}, socket) do
    expanded = socket.assigns.expanded

    expanded =
      if MapSet.member?(expanded, id),
        do: MapSet.delete(expanded, id),
        else: MapSet.put(expanded, id)

    {:noreply, assign(socket, expanded: expanded)}
  end

  def handle_event("comment", %{"call_id" => id, "text" => text}, socket) do
    with_call(socket, id, fn call, admin ->
      case Calls.add_comment(call, text, admin) do
        {:error, :blank} -> put_flash(socket, :error, "Write a comment first.")
        result -> saved(socket, result, "Comment added.")
      end
    end)
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin ->
      case Calls.soft_delete(call) do
        {:ok, call} ->
          socket |> load() |> assign(undo: %{id: call.id, name: call.restaurant_name})

        result ->
          saved(socket, result, nil)
      end
    end)
  end

  def handle_event("undo", _params, socket) do
    case socket.assigns.undo do
      %{id: id} -> handle_event("restore", %{"id" => id}, socket)
      nil -> {:noreply, socket}
    end
  end

  def handle_event("dismiss_undo", _params, socket), do: {:noreply, assign(socket, undo: nil)}

  def handle_event("restore", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin ->
      saved(socket, Calls.restore(call), "#{call.restaurant_name} is back.")
    end)
  end

  # ---------------------------------------------------------------------------
  # New call / Edit (one form)
  # ---------------------------------------------------------------------------

  def handle_event("new", _params, socket) do
    form = %{"status" => "new", "priority" => "medium", "tags" => []}
    {:noreply, assign(socket, form: :new, form_params: form, form_error: nil, dups: [])}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    with_call(socket, id, fn call, _admin ->
      form =
        call
        |> Map.take([
          :restaurant_name,
          :contact_name,
          :city,
          :state,
          :zip,
          :status,
          :priority,
          :tags
        ])
        |> Map.new(fn {k, v} -> {to_string(k), v || ""} end)
        |> Map.merge(%{
          "phone" => Udo.Leads.format_phone(call.phone),
          "follow_up_local" => ny_local(call.follow_up_at),
          "comment" => latest_comment_field(call, "text") || ""
        })

      assign(socket,
        form: call,
        form_params: form,
        form_error: nil,
        dups: Calls.phone_matches(call.phone, call.id)
      )
    end)
  end

  def handle_event("form_change", %{"call" => p}, socket) do
    {:noreply,
     assign(socket,
       form_params: p,
       dups: Calls.phone_matches(p["phone"], form_id(socket.assigns.form))
     )}
  end

  def handle_event("form_cancel", _params, socket),
    do: {:noreply, assign(socket, form: nil, form_error: nil)}

  def handle_event("form_save", %{"call" => p}, socket) do
    admin_only(socket, fn admin ->
      attrs = form_attrs(p)

      result =
        case socket.assigns.form do
          :new ->
            Calls.create(attrs, admin)

          %Call{id: id} ->
            with {:ok, call} <- Calls.fetch(id),
                 {:ok, call} <- Calls.update(call, attrs) do
              latest_at = latest_comment_field(socket.assigns.form, "at")
              Calls.edit_latest_comment(call, p["comment"], latest_at, admin)
            end
        end

      case result do
        {:ok, call} ->
          msg =
            case Calls.phone_matches(call.phone, call.id) do
              [] -> "Saved #{call.restaurant_name}."
              dups -> "Saved #{call.restaurant_name}. Same phone as: #{dup_names(dups)}."
            end

          socket |> assign(form: nil) |> load() |> put_flash(:info, msg)

        {:error, %Ecto.Changeset{} = cs} ->
          assign(socket, form_params: p, form_error: error_text(cs))

        {:error, _} ->
          socket |> assign(form: nil) |> load() |> put_flash(:error, "Call not found.")
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp admin_only(socket, fun) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin),
      do: {:noreply, fun.(admin)},
      else: {:noreply, put_flash(socket, :error, "Admins only.")}
  end

  defp with_call(socket, id, fun) do
    admin_only(socket, fn admin ->
      case Calls.fetch(id) do
        {:ok, call} -> fun.(call, admin)
        error -> saved(socket, error, nil)
      end
    end)
  end

  defp saved(socket, {:ok, _call}, msg),
    do: socket |> assign(picker: nil, logging: nil) |> load() |> put_flash(:info, msg)

  defp saved(socket, {:error, %Ecto.Changeset{} = cs}, _msg),
    do: put_flash(socket, :error, error_text(cs))

  defp saved(socket, {:error, _}, _msg),
    do: socket |> load() |> put_flash(:error, "Call not found.")

  defp error_text(cs) do
    cs
    |> Ecto.Changeset.traverse_errors(&UdoWeb.Admin.AdminCallJSON.error_message/1)
    |> Enum.map_join(". ", fn {field, msgs} -> "#{field_name(field)} #{Enum.join(msgs, ", ")}" end)
  end

  defp field_name(:follow_up_at), do: "Follow-up date"
  defp field_name(:restaurant_name), do: "Restaurant name"
  defp field_name(field), do: Phoenix.Naming.humanize(field)

  defp form_id(%Call{id: id}), do: id
  defp form_id(_), do: nil

  # A field of the newest comment (comments are newest first), or nil.
  defp latest_comment_field(%Call{comments: [latest | _]}, key), do: latest[key]
  defp latest_comment_field(_, _key), do: nil

  defp form_attrs(p) do
    p
    |> Map.take(~w(restaurant_name contact_name phone city state zip status priority comment))
    |> Map.put("tags", Enum.reject(p["tags"] || [], &(&1 == "")))
    |> Map.put("follow_up_at", follow_up_from(p))
  end

  # A preset wins; else the date box (New York time); blank means no follow-up.
  defp follow_up_from(p) do
    if p["follow_up"] in Enum.map(Calls.presets(), &elem(&1, 0)),
      do: Calls.preset(p["follow_up"]),
      else: Calls.ny_local_to_utc(p["follow_up_local"])
  end

  defp dup_names(dups), do: Enum.map_join(dups, ", ", &"#{&1.name} (#{&1.type})")

  defp flip(:asc), do: :desc
  defp flip(:desc), do: :asc

  defp list_path(params, page) do
    sort = params["sort"] || Calls.default_sort()

    # Short URLs: leave out empty filters, page 1, the default sort and its usual direction.
    query =
      params
      |> Map.put("page", to_string(page))
      |> Enum.reject(fn {k, v} ->
        v in [nil, ""] or
          {k, v} in [{"page", "1"}, {"sort", Calls.default_sort()}, {"tab", "all"}] or
          (k == "dir" and v == to_string(Calls.default_dir(sort)))
      end)
      |> Map.new()

    ~p"/a/calls?#{query}"
  end

  defp tab_path(params, tab), do: list_path(Map.put(params, "tab", tab), 1)

  defp fmt_ny(nil), do: "—"
  defp fmt_ny(dt), do: dt |> Calls.to_ny() |> Calendar.strftime("%a %b %-d, %-I:%M %p")

  defp fmt_iso(iso) do
    case DateTime.from_iso8601(iso || "") do
      {:ok, dt, _} -> fmt_ny(dt)
      _ -> ""
    end
  end

  # For <input type="datetime-local">, in New York time.
  defp ny_local(nil), do: ""
  defp ny_local(dt), do: dt |> Calls.to_ny() |> Calendar.strftime("%Y-%m-%dT%H:%M")

  defp overdue?(%{follow_up_at: nil}, _now), do: false
  defp overdue?(%{follow_up_at: at}, now), do: DateTime.compare(at, now) == :lt

  defp follow_up_ok?(status), do: status not in Call.no_follow_up_statuses()

  defp status_class(status), do: Map.get(@status_colors, status, "bg-gray-100 text-gray-700")

  defp priority_class(priority),
    do: Map.get(@priority_colors, priority, "bg-gray-100 text-gray-600")

  # Small on a desktop, at least 44px tall on a phone.
  defp btn(active?) do
    [
      "min-h-11 sm:min-h-0 px-3 py-1 rounded-lg text-xs font-semibold border whitespace-nowrap",
      if(active?,
        do: "bg-orange-500 border-orange-500 text-white",
        else: "bg-white border-gray-200 text-gray-700 hover:bg-gray-50"
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <div id="calls-page" class="max-w-6xl mx-auto" phx-hook=".CopyPhone">
      <div class="flex items-center gap-3 mb-4">
        <.link
          navigate={~p"/a"}
          class="text-gray-400 hover:text-gray-600 transition"
          aria-label="Back to admin"
        >
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">☎️ Calls</h1>
        <button
          id="call-new"
          type="button"
          phx-click="new"
          class="ml-auto min-h-11 sm:min-h-0 px-4 py-2 rounded-lg text-sm font-semibold bg-orange-500 text-white hover:bg-orange-600"
        >
          + New call
        </button>
      </div>

      <form id="calls-search" phx-change="search" phx-submit="search" class="relative mb-4">
        <svg
          class="pointer-events-none absolute left-3 top-1/2 h-5 w-5 -translate-y-1/2 text-gray-400"
          fill="none"
          stroke="currentColor"
          viewBox="0 0 24 24"
        >
          <path
            stroke-linecap="round"
            stroke-linejoin="round"
            stroke-width="2"
            d="M21 21l-4.35-4.35M17 11a6 6 0 11-12 0 6 6 0 0112 0z"
          />
        </svg>
        <input
          type="search"
          name="q"
          value={@filters["q"]}
          placeholder="Search restaurant, contact, phone, city, zip or comments"
          phx-debounce="300"
          autocomplete="off"
          aria-label="Search calls"
          class="w-full rounded-xl border border-gray-200 bg-white py-3 pl-10 pr-3 text-base"
        />
      </form>

      <nav class="flex gap-2 mb-4 border-b border-gray-200" aria-label="Tabs">
        <.link
          id="tab-all"
          patch={tab_path(@params, "all")}
          class={[
            "px-3 py-2 -mb-px border-b-2 text-sm font-semibold",
            (@tab == :all && "border-orange-500 text-orange-600") ||
              "border-transparent text-gray-500 hover:text-gray-800"
          ]}
        >
          All calls
        </.link>
        <.link
          id="tab-follow-ups"
          patch={tab_path(@params, "follow-ups")}
          class={[
            "px-3 py-2 -mb-px border-b-2 text-sm font-semibold",
            (@tab == :follow_ups && "border-orange-500 text-orange-600") ||
              "border-transparent text-gray-500 hover:text-gray-800"
          ]}
        >
          Follow-ups
          <span
            :if={@fu_count > 0}
            id="fu-badge"
            class="ml-1 rounded-full bg-red-600 px-2 py-0.5 text-xs text-white"
          >{@fu_count}</span>
        </.link>
      </nav>

      <div :if={@tab == :all}>
        <form
          id="calls-filter"
          phx-change="filter"
          phx-submit="filter"
          class="grid grid-cols-1 sm:flex sm:flex-wrap gap-2 mb-4"
        >
          <select name="status" class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
            <option value="">All statuses</option>
            <option :for={{k, l} <- Call.statuses()} value={k} selected={@filters["status"] == k}>
              {l}
            </option>
          </select>
          <select name="priority" class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
            <option value="">All priorities</option>
            <option :for={p <- Call.priorities()} value={p} selected={@filters["priority"] == p}>
              {String.capitalize(p)}
            </option>
          </select>
          <select name="tag" class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
            <option value="">All tags</option>
            <option :for={{k, l} <- Call.tags()} value={k} selected={@filters["tag"] == k}>
              {l}
            </option>
          </select>
          <input
            type="text"
            name="city"
            value={@filters["city"]}
            placeholder="City"
            phx-debounce="300"
            class="rounded-lg border border-gray-200 px-3 py-2 text-sm sm:w-36"
          />
          <select
            id="calls-sort"
            name="sort"
            class="rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm"
            aria-label="Sort by"
          >
            <option :for={s <- Calls.sorts()} value={s} selected={@sort == s}>
              Sort: {sort_label(s)}
            </option>
          </select>
          <label class="flex items-center gap-2 text-sm text-gray-700 min-h-11 sm:min-h-0">
            <input
              type="checkbox"
              name="deleted"
              value="1"
              checked={@filters["deleted"] == "1"}
              class="rounded"
            /> Show deleted
          </label>
        </form>

        <p class="text-sm text-gray-500 mb-2">
          {@total} {if @total == 1, do: "restaurant", else: "restaurants"}
        </p>

        <.call_list
          id="calls-all"
          calls={@rows}
          now={@now}
          picker={@picker}
          logging={@logging}
          expanded={@expanded}
          sort={@sort}
          dir={@dir}
          sortable
          empty="No calls here yet. Tap + New call to add one."
        />

        <div :if={@total > Calls.per_page()} class="mt-4 flex items-center gap-3 text-sm">
          <.link
            :if={@page > 1}
            patch={list_path(@params, @page - 1)}
            class="px-3 py-2 rounded-lg border border-gray-200 bg-white"
          >← Prev</.link>
          <span class="text-gray-500">Page {@page} of {div(
            @total + Calls.per_page() - 1,
            Calls.per_page()
          )}</span>
          <.link
            :if={@page * Calls.per_page() < @total}
            patch={list_path(@params, @page + 1)}
            class="px-3 py-2 rounded-lg border border-gray-200 bg-white"
          >Next →</.link>
        </div>
      </div>

      <div :if={@tab == :follow_ups} class="space-y-6">
        <section
          :for={
            {key, title, tone} <- [
              {:overdue, "Overdue", "text-red-600"},
              {:today, "Today", "text-gray-900"},
              {:upcoming, "Upcoming", "text-gray-900"}
            ]
          }
          id={"fu-#{key}"}
        >
          <h2 class={["text-sm font-bold uppercase tracking-wide mb-2", tone]}>
            {title} · {length(@groups[key])}
          </h2>
          <.call_list
            id={"fu-list-#{key}"}
            calls={@groups[key]}
            now={@now}
            picker={@picker}
            logging={@logging}
            expanded={@expanded}
            empty="Nothing here."
          />
        </section>
      </div>

      <.call_form :if={@form} form={@form} params={@form_params} error={@form_error} dups={@dups} />
      <.tags_modal :if={@tags_for} c={@tags_for} />

      <div
        :if={@undo}
        id="undo-toast"
        class="fixed bottom-4 inset-x-4 sm:inset-x-auto sm:right-6 sm:w-96 z-50 flex items-center gap-3 rounded-xl bg-gray-900 px-4 py-2 text-white shadow-lg"
        role="status"
      >
        <span class="flex-1 text-sm">Deleted {@undo.name}</span>
        <button
          id="undo-delete"
          type="button"
          phx-click="undo"
          class="min-h-11 px-3 font-semibold text-orange-300 hover:text-orange-200"
        >Undo</button>
        <button
          type="button"
          phx-click="dismiss_undo"
          class="min-h-11 px-2 text-gray-400 hover:text-white"
          aria-label="Close"
        >✕</button>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyPhone">
        // Copy buttons: put the phone (data-copy) on the clipboard, flash "Copied".
        export default {
          mounted() {
            this.el.addEventListener("click", e => {
              const btn = e.target.closest("[data-copy]")
              if (!btn || !navigator.clipboard) return
              navigator.clipboard.writeText(btn.dataset.copy).then(() => {
                const old = btn.textContent
                btn.textContent = "Copied"
                setTimeout(() => (btn.textContent = old), 1000)
              })
            })
          }
        }
      </script>
    </div>
    """
  end

  defp sort_label("last_called"), do: "Last called"
  defp sort_label("follow_up"), do: "Follow-up date"
  defp sort_label("priority"), do: "Priority"
  defp sort_label("name"), do: "Restaurant name"
  defp sort_label("city"), do: "City"
  defp sort_label("status"), do: "Status"
  defp sort_label("added"), do: "Date added"

  attr :id, :string, required: true
  attr :calls, :list, required: true
  attr :now, DateTime, required: true
  attr :picker, :map
  attr :logging, :map
  attr :expanded, :any, required: true
  attr :sort, :string
  attr :dir, :atom
  attr :sortable, :boolean, default: false
  attr :empty, :string, required: true

  # Each call twice: a row from 640px up, a card below it. Only one shows (Tailwind sm:).
  defp call_list(assigns) do
    ~H"""
    <div id={@id}>
      <p
        :if={@calls == []}
        class="rounded-xl border border-dashed border-gray-200 bg-white px-4 py-8 text-center text-sm text-gray-400"
      >
        {@empty}
      </p>

      <div :if={@calls != []} class="hidden sm:block rounded-xl border border-gray-200 bg-white">
        <div class="grid grid-cols-12 gap-3 border-b border-gray-200 bg-gray-50 px-4 py-2 text-xs font-semibold text-gray-600 rounded-t-xl">
          <.sort_head
            class="col-span-3"
            by="name"
            label="Restaurant"
            sortable={@sortable}
            sort={@sort}
            dir={@dir}
          />
          <div class="col-span-2">Phone</div>
          <.sort_head
            class="col-span-2"
            by="status"
            label="Status"
            sortable={@sortable}
            sort={@sort}
            dir={@dir}
          />
          <.sort_head
            class="col-span-2"
            by="follow_up"
            label="Follow-up"
            sortable={@sortable}
            sort={@sort}
            dir={@dir}
          />
          <.sort_head
            class="col-span-2"
            by="last_called"
            label="Last called"
            sortable={@sortable}
            sort={@sort}
            dir={@dir}
          />
          <div class="col-span-1"></div>
        </div>
        <div
          :for={c <- @calls}
          id={"call-#{c.id}"}
          class={["border-b border-gray-100 px-4 py-3 last:border-b-0", c.deleted_at && "opacity-60"]}
        >
          <div class="grid grid-cols-12 gap-3 text-sm">
            <div class="col-span-3 min-w-0">
              <p class="font-semibold text-gray-900">
                {c.restaurant_name}
                <span class={[
                  "ml-1 rounded-full px-2 py-0.5 text-xs font-semibold",
                  priority_class(c.priority)
                ]}>{String.capitalize(c.priority)}</span>
              </p>
              <p class="text-xs text-gray-500">
                {[c.contact_name, place(c)] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")}
              </p>
              <.latest_comment call={c} />
            </div>
            <div class="col-span-2"><.phone call={c} /></div>
            <div class="col-span-2">
              <span class={["rounded-full px-2 py-0.5 text-xs font-semibold", status_class(c.status)]}>{Call.status_label(
                c.status
              )}</span>
            </div>
            <div class={[
              "col-span-2 text-xs",
              (overdue?(c, @now) && "font-semibold text-red-600") || "text-gray-700"
            ]}>
              {fmt_ny(c.follow_up_at)}
            </div>
            <div class="col-span-2 text-xs text-gray-700">
              {fmt_ny(c.last_called_at)}
              <p class="text-gray-500">
                {c.call_count} {if c.call_count == 1, do: "call", else: "calls"}
              </p>
            </div>
            <div class="col-span-1 flex justify-end">
              <.edit_button c={c} />
            </div>
          </div>
          <.row_actions c={c} prefix="row" picker={@picker} logging={@logging} />
          <.expanded_panel :if={MapSet.member?(@expanded, c.id)} c={c} prefix="row" />
        </div>
      </div>

      <div :if={@calls != []} class="sm:hidden space-y-3">
        <div
          :for={c <- @calls}
          id={"call-card-#{c.id}"}
          class={["rounded-xl border border-gray-200 bg-white p-4", c.deleted_at && "opacity-60"]}
        >
          <div class="flex items-start gap-2">
            <p class="flex-1 min-w-0 font-semibold text-gray-900 break-words">{c.restaurant_name}</p>
            <span class={[
              "shrink-0 rounded-full px-2 py-0.5 text-xs font-semibold",
              status_class(c.status)
            ]}>{Call.status_label(c.status)}</span>
            <.edit_button c={c} />
          </div>
          <p
            :if={c.follow_up_at}
            class={[
              "mt-1 text-xs",
              (overdue?(c, @now) && "font-semibold text-red-600") || "text-gray-600"
            ]}
          >
            Next: {fmt_ny(c.follow_up_at)}
          </p>
          <div class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
            <.phone call={c} big />
            <span :if={c.contact_name} class="text-sm text-gray-600">{c.contact_name}</span>
          </div>
          <p class="mt-1 text-xs text-gray-500">
            {[
              place(c),
              "#{c.call_count} calls",
              c.last_called_at && "last #{fmt_ny(c.last_called_at)}"
            ]
            |> Enum.reject(&(&1 in [nil, ""]))
            |> Enum.join(" · ")}
          </p>
          <.latest_comment call={c} />
          <.row_actions c={c} prefix="card" picker={@picker} logging={@logging} />
          <.expanded_panel :if={MapSet.member?(@expanded, c.id)} c={c} prefix="card" />
        </div>
      </div>
    </div>
    """
  end

  attr :class, :string, default: nil
  attr :by, :string, required: true
  attr :label, :string, required: true
  attr :sortable, :boolean, default: false
  attr :sort, :string
  attr :dir, :atom

  defp sort_head(assigns) do
    ~H"""
    <div class={@class}>
      <button
        :if={@sortable}
        type="button"
        phx-click="sort"
        phx-value-by={@by}
        data-sort={@by}
        class="font-semibold hover:text-gray-900"
      >
        {@label}<span :if={@sort == @by}>{if @dir == :asc, do: " ↑", else: " ↓"}</span>
      </button>
      <span :if={!@sortable}>{@label}</span>
    </div>
    """
  end

  attr :call, :map, required: true
  attr :big, :boolean, default: false

  defp phone(assigns) do
    ~H"""
    <span :if={@call.phone} class="inline-flex items-center gap-2">
      <a
        href={"tel:+1" <> @call.phone}
        class={["font-semibold text-orange-600 hover:underline", @big && "text-base py-2"]}
      >
        {Udo.Leads.format_phone(@call.phone)}
      </a>
      <button
        type="button"
        data-copy={Udo.Leads.format_phone(@call.phone)}
        class={["text-xs text-gray-400 hover:text-gray-700", @big && "min-h-11 px-2"]}
      >Copy</button>
    </span>
    <span :if={!@call.phone} class="text-xs text-gray-400">No phone</span>
    """
  end

  attr :call, :map, required: true

  defp latest_comment(assigns) do
    assigns = assign(assigns, :latest, List.first(assigns.call.comments))

    ~H"""
    <p :if={@latest} class="mt-1 text-xs text-gray-600 line-clamp-2">
      <span class="font-semibold">{@latest["by_name"] || "Admin"}:</span> {@latest["text"]}
    </p>
    """
  end

  attr :c, :map, required: true
  attr :prefix, :string, required: true
  attr :picker, :map
  attr :logging, :map

  # The one-click buttons, shared by the desktop row and the phone card.
  defp row_actions(assigns) do
    ~H"""
    <div class="mt-3 space-y-2">
      <div class="flex flex-wrap items-center gap-1.5">
        <button
          :for={p <- Call.priorities()}
          type="button"
          phx-click="priority"
          phx-value-id={@c.id}
          phx-value-priority={p}
          data-priority={p}
          class={btn(@c.priority == p)}
        >
          {priority_short(p)}
        </button>
        <span class="mx-1 hidden sm:inline text-gray-300">|</span>
        <button
          :if={follow_up_ok?(@c.status)}
          type="button"
          phx-click="open_picker"
          phx-value-id={@c.id}
          phx-value-status={@c.status}
          data-role="follow-up"
          class={btn(false)}
        >
          {if @c.follow_up_at, do: "📅 #{fmt_ny(@c.follow_up_at)}", else: "+ Follow-up"}
        </button>
        <button
          type="button"
          phx-click="open_log"
          phx-value-id={@c.id}
          data-role="log"
          class={btn(false)}
        >Log call</button>
        <button
          type="button"
          phx-click="toggle_expand"
          phx-value-id={@c.id}
          data-role="expand"
          class={btn(false)}
        >
          Comments ({length(@c.comments)})
        </button>
        <button
          :if={!@c.deleted_at}
          type="button"
          phx-click="delete"
          phx-value-id={@c.id}
          data-role="delete"
          class="min-h-11 sm:min-h-0 px-3 py-1 text-xs text-gray-400 hover:text-red-600"
        >
          Delete
        </button>
        <button
          :if={@c.deleted_at}
          type="button"
          phx-click="restore"
          phx-value-id={@c.id}
          data-role="restore"
          class={btn(true)}
        >
          Restore
        </button>
      </div>
      <.tag_button c={@c} />

      <.follow_up_picker
        :if={@picker && @picker.id == @c.id}
        c={@c}
        prefix={@prefix}
        status={@picker.status}
      />
      <.log_form
        :if={@logging && @logging.id == @c.id}
        c={@c}
        prefix={@prefix}
        status={@logging.status}
      />
    </div>
    """
  end

  attr :c, :map, required: true

  # On the right of every row and card: opens the edit modal for the whole record.
  defp edit_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="edit"
      phx-value-id={@c.id}
      data-role="edit"
      aria-label={"Edit #{@c.restaurant_name}"}
      class="shrink-0 min-h-11 sm:min-h-0 px-3 py-1 rounded-lg text-xs font-semibold border border-orange-500 text-orange-600 bg-white hover:bg-orange-50"
    >
      Edit
    </button>
    """
  end

  attr :c, :map, required: true

  # Only the picked tags (plain chips), then an Edit button that opens the tags modal.
  defp tag_button(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-1">
      <span :if={@c.tags == []} class="text-xs text-gray-400">No tags</span>
      <span
        :for={t <- @c.tags}
        data-tag={t}
        class="rounded-full bg-orange-50 border border-orange-200 px-2.5 py-0.5 text-xs font-semibold text-orange-700"
      >
        {Call.tag_label(t)}
      </span>
      <button
        type="button"
        phx-click="open_tags"
        phx-value-id={@c.id}
        data-role="tags"
        class={btn(false)}
        aria-label={"Edit tags for #{@c.restaurant_name}"}
      >
        Edit tags
      </button>
    </div>
    """
  end

  attr :c, :map, required: true

  # Every tag as a checkbox. Pick as many as you like, then Save (one update).
  defp tags_modal(assigns) do
    ~H"""
    <div
      id="tags-modal"
      class="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 sm:px-4"
      phx-window-keydown="close_tags"
      phx-key="escape"
    >
      <form
        id="tags-form"
        phx-submit="save_tags"
        class="w-full sm:max-w-sm max-h-[92vh] overflow-y-auto rounded-t-2xl sm:rounded-2xl bg-white p-5 shadow-xl"
        role="dialog"
        aria-modal="true"
        aria-labelledby="tags-title"
      >
        <h2 id="tags-title" class="text-lg font-bold text-gray-900">Tags</h2>
        <p class="text-sm text-gray-500">{@c.restaurant_name}. Pick all that apply.</p>
        <input type="hidden" name="call_id" value={@c.id} />
        <input type="hidden" name="tags[]" value="" />
        <div class="mt-3 grid gap-1">
          <label
            :for={{k, l} <- Call.tags()}
            class="flex items-center gap-3 rounded-lg px-2 min-h-11 text-sm text-gray-800 hover:bg-gray-50"
          >
            <input
              type="checkbox"
              name="tags[]"
              value={k}
              checked={k in @c.tags}
              class="w-5 h-5 rounded"
            />
            {l}
          </label>
        </div>
        <div class="mt-4 flex gap-2">
          <button
            class="flex-1 min-h-11 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700"
            phx-disable-with="Saving…"
          >
            Save
          </button>
          <button
            type="button"
            phx-click="close_tags"
            class="flex-1 min-h-11 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100"
          >
            Cancel
          </button>
        </div>
      </form>
    </div>
    """
  end

  defp priority_short("high"), do: "High"
  defp priority_short("medium"), do: "Med"
  defp priority_short("low"), do: "Low"

  attr :c, :map, required: true
  attr :prefix, :string, required: true
  attr :status, :string, required: true

  defp follow_up_picker(assigns) do
    ~H"""
    <div
      id={"#{@prefix}-picker-#{@c.id}"}
      class="rounded-lg border border-orange-200 bg-orange-50 p-3"
    >
      <p class="mb-2 text-xs font-semibold text-gray-700">
        {if @status == "follow_up", do: "Call back when?", else: "Follow up when? (optional)"}
      </p>
      <div class="flex flex-wrap gap-1.5">
        <button
          :for={{k, l} <- Calls.presets()}
          type="button"
          phx-click="preset"
          phx-value-id={@c.id}
          phx-value-status={@status}
          phx-value-preset={k}
          data-preset={k}
          class={btn(false)}
        >
          {l}
        </button>
      </div>
      <form phx-submit="custom_follow_up" class="mt-2 flex flex-wrap items-center gap-2">
        <input type="hidden" name="call_id" value={@c.id} />
        <input type="hidden" name="status" value={@status} />
        <input
          type="datetime-local"
          name="at"
          required
          value={ny_local(@c.follow_up_at)}
          aria-label="Custom date and time (New York time)"
          class="rounded-lg border border-gray-300 px-2 py-1.5 text-sm"
        />
        <button class={btn(true)}>Save</button>
        <button
          type="button"
          phx-click="close_picker"
          class="min-h-11 sm:min-h-0 px-2 text-xs text-gray-500"
        >Cancel</button>
        <button
          :if={@c.follow_up_at && @c.status != "follow_up"}
          type="button"
          phx-click="clear_follow_up"
          phx-value-id={@c.id}
          class="min-h-11 sm:min-h-0 px-2 text-xs text-gray-500 hover:text-red-600"
        >
          Remove date
        </button>
      </form>
    </div>
    """
  end

  attr :c, :map, required: true
  attr :prefix, :string, required: true
  attr :status, :string, required: true

  defp log_form(assigns) do
    ~H"""
    <form
      id={"#{@prefix}-log-#{@c.id}"}
      phx-submit="log_call"
      phx-change="log_change"
      class="rounded-lg border border-gray-200 bg-gray-50 p-3 space-y-2"
    >
      <input type="hidden" name="call_id" value={@c.id} />
      <label class="block text-xs font-semibold text-gray-700">
        How did it go?
        <select
          name="status"
          class="mt-1 w-full sm:w-auto rounded-lg border border-gray-300 bg-white px-2 py-1.5 text-sm"
        >
          <option :for={{k, l} <- Call.statuses()} value={k} selected={@status == k}>{l}</option>
        </select>
      </label>
      <.follow_up_fields
        :if={follow_up_ok?(@status)}
        value={ny_local(@c.follow_up_at)}
        required={@status == "follow_up"}
      />
      <textarea
        name="comment"
        rows="2"
        maxlength="2000"
        placeholder="What did they say?"
        class="w-full rounded-lg border border-gray-300 px-2 py-1.5 text-sm"
      ></textarea>
      <div class="flex gap-2">
        <button class={btn(true)} phx-disable-with="Saving…">Save call</button>
        <button
          type="button"
          phx-click="close_log"
          class="min-h-11 sm:min-h-0 px-2 text-xs text-gray-500"
        >Cancel</button>
      </div>
    </form>
    """
  end

  attr :value, :string, required: true
  attr :required, :boolean, default: false
  attr :name, :string, default: nil

  # Preset menu + a date box (New York time). A preset wins over the box.
  defp follow_up_fields(assigns) do
    ~H"""
    <div class="flex flex-wrap items-end gap-2">
      <label class="block text-xs font-semibold text-gray-700">
        Follow-up{if @required, do: " (needed)", else: ""}
        <select
          name={input_name(@name, "follow_up")}
          class="mt-1 block rounded-lg border border-gray-300 bg-white px-2 py-1.5 text-sm"
        >
          <option value="">Use the date →</option>
          <option :for={{k, l} <- Calls.presets()} value={k}>{l}</option>
        </select>
      </label>
      <input
        type="datetime-local"
        name={input_name(@name, "follow_up_local")}
        value={@value}
        aria-label="Follow-up date and time (New York time)"
        class="rounded-lg border border-gray-300 px-2 py-1.5 text-sm"
      />
    </div>
    """
  end

  defp input_name(nil, key), do: key
  defp input_name(form, key), do: "#{form}[#{key}]"

  attr :c, :map, required: true
  attr :prefix, :string, required: true

  defp expanded_panel(assigns) do
    ~H"""
    <div
      id={"#{@prefix}-more-#{@c.id}"}
      class="mt-3 rounded-lg border border-gray-100 bg-gray-50 p-3 space-y-3"
    >
      <form phx-submit="comment" class="flex flex-col sm:flex-row gap-2">
        <input type="hidden" name="call_id" value={@c.id} />
        <textarea
          name="text"
          rows="2"
          maxlength="2000"
          placeholder="Add a comment"
          class="flex-1 rounded-lg border border-gray-300 px-2 py-1.5 text-sm"
        ></textarea>
        <button class={btn(true)}>Add</button>
      </form>
      <ul id={"#{@prefix}-comments-#{@c.id}"} class="space-y-2 text-sm">
        <li :if={@c.comments == []} class="text-xs text-gray-400">No comments yet.</li>
        <li :for={m <- @c.comments}>
          <span class="font-semibold text-gray-900">{m["by_name"] || "Admin"}:</span>
          <span class="whitespace-pre-line text-gray-700">{m["text"]}</span>
          <span class="block text-xs text-gray-400">{fmt_iso(m["at"])}</span>
        </li>
      </ul>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :params, :map, required: true
  attr :error, :string
  attr :dups, :list, required: true

  defp call_form(assigns) do
    ~H"""
    <div
      id="call-modal"
      class="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 sm:px-4"
      phx-window-keydown="form_cancel"
      phx-key="escape"
    >
      <form
        id="call-form"
        phx-submit="form_save"
        phx-change="form_change"
        class="w-full sm:max-w-lg max-h-[92vh] overflow-y-auto rounded-t-2xl sm:rounded-2xl bg-white p-5 shadow-xl space-y-3"
        role="dialog"
        aria-modal="true"
        aria-labelledby="call-form-title"
      >
        <h2 id="call-form-title" class="text-lg font-bold text-gray-900">
          {if @form == :new, do: "New call", else: "Edit call"}
        </h2>
        <.text_field
          name="restaurant_name"
          label="Restaurant"
          params={@params}
          required
          maxlength="120"
        />
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <.text_field name="contact_name" label="Contact" params={@params} maxlength="80" />
          <.text_field
            name="phone"
            label="Phone"
            params={@params}
            type="tel"
            maxlength="20"
            placeholder="(202) 555-0147"
          />
        </div>
        <div
          :if={@dups != []}
          id="call-dup-warning"
          class="rounded-lg bg-amber-50 border border-amber-200 px-3 py-2 text-xs text-amber-800"
        >
          This phone is already on: {dup_names(@dups)}. You can still save.
        </div>
        <div class="grid grid-cols-3 gap-3">
          <.text_field name="city" label="City" params={@params} maxlength="80" />
          <.text_field name="state" label="State" params={@params} maxlength="2" class="uppercase" />
          <.text_field name="zip" label="Zip" params={@params} maxlength="10" />
        </div>
        <div class="grid grid-cols-2 gap-3">
          <label class="block text-sm font-semibold text-gray-700">
            Status
            <select
              name="call[status]"
              class="mt-1 w-full rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm"
            >
              <option :for={{k, l} <- Call.statuses()} value={k} selected={@params["status"] == k}>
                {l}
              </option>
            </select>
          </label>
          <label class="block text-sm font-semibold text-gray-700">
            Priority
            <select
              name="call[priority]"
              class="mt-1 w-full rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm"
            >
              <option :for={p <- Call.priorities()} value={p} selected={@params["priority"] == p}>
                {String.capitalize(p)}
              </option>
            </select>
          </label>
        </div>
        <fieldset>
          <legend class="text-sm font-semibold text-gray-700">Tags</legend>
          <input type="hidden" name="call[tags][]" value="" />
          <div class="mt-1 grid grid-cols-2 gap-1">
            <label
              :for={{k, l} <- Call.tags()}
              class="flex items-center gap-2 text-sm text-gray-700 min-h-11 sm:min-h-0"
            >
              <input
                type="checkbox"
                name="call[tags][]"
                value={k}
                checked={k in List.wrap(@params["tags"])}
                class="rounded"
              /> {l}
            </label>
          </div>
        </fieldset>
        <.follow_up_fields
          :if={follow_up_ok?(@params["status"])}
          name="call"
          value={@params["follow_up_local"] || ""}
          required={@params["status"] == "follow_up"}
        />
        <label class="block text-sm font-semibold text-gray-700">
          {cond do
            @form == :new -> "First comment"
            @form.comments != [] -> "Latest comment"
            true -> "Add a comment"
          end}
          <textarea
            name="call[comment]"
            rows="2"
            maxlength="2000"
            class="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
          >{@params["comment"]}</textarea>
        </label>
        <p :if={@error} id="call-form-error" class="text-sm font-semibold text-red-600">{@error}</p>
        <div class="flex gap-2 pt-1">
          <button
            class="flex-1 min-h-11 rounded-xl bg-green-600 px-4 py-2.5 text-sm font-bold text-white hover:bg-green-700"
            phx-disable-with="Saving…"
          >Save</button>
          <button
            type="button"
            phx-click="form_cancel"
            class="flex-1 min-h-11 rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100"
          >Cancel</button>
        </div>
      </form>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :params, :map, required: true
  attr :type, :string, default: "text"
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(required maxlength placeholder)

  defp text_field(assigns) do
    ~H"""
    <label class="block text-sm font-semibold text-gray-700">
      {@label}
      <input
        type={@type}
        name={"call[#{@name}]"}
        value={@params[@name]}
        class={["mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-sm font-normal", @class]}
        {@rest}
      />
    </label>
    """
  end

  defp place(c), do: [c.city, c.state] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(", ")
end
