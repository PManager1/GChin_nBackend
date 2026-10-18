defmodule UdoWeb.AdminSelfieLive do
  use UdoWeb, :live_view

  # /a/selfie — worker selfies (Udo.Orders.Selfie): when workers must take one to go online
  # (Off / First time / Every time), each worker's latest selfie next to their profile photo,
  # "Ask for selfie" and "Reject". Photos are private: the page shows 10-minute signed links,
  # made again every 5 minutes so a page left open never shows broken photos.

  alias Udo.Orders.Selfie

  on_mount {UdoWeb.AdminLive, :require_admin}

  @resign_ms 5 * 60 * 1000

  @modes [
    {"off", "Off", "Workers go online without a selfie."},
    {"first_time", "First time only", "One selfie before their very first go-online."},
    {"every_time", "Every time", "A fresh selfie each time they tap Go online."}
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :resign, @resign_ms)

    {:ok,
     socket
     |> assign(
       page_title: "Selfies · Admin",
       modes: @modes,
       mode: Udo.SiteVariables.selfie_mode(),
       bucket?: Selfie.bucket() != nil,
       search: "",
       open_id: nil,
       older: %{},
       reject_id: nil
     )
     |> load_workers(), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, socket |> assign(search: q) |> load_workers()}

  def handle_event("set_mode", %{"mode" => mode}, socket) do
    :ok = Selfie.put_mode(mode, socket.assigns.current_user.id)
    {:noreply, socket |> assign(mode: Udo.SiteVariables.selfie_mode()) |> put_flash(:info, "Selfie setting saved")}
  end

  def handle_event("warn_workers", _params, socket) do
    Udo.Push.notify_providers(
      "Selfie check is coming",
      "Soon you'll take a quick selfie before going online, to confirm it's you.",
      %{"type" => "admin_broadcast"}
    )

    {:noreply, put_flash(socket, :info, "Sent to all workers")}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    {:noreply, assign(socket, open_id: if(socket.assigns.open_id == id, do: nil, else: id), reject_id: nil) |> sign_links()}
  end

  def handle_event("ask", %{"id" => id}, socket) do
    :ok = Selfie.request(id, socket.assigns.current_user.id)
    {:noreply, socket |> load_workers() |> put_flash(:info, "Selfie requested")}
  end

  def handle_event("start_reject", %{"id" => id}, socket), do: {:noreply, assign(socket, reject_id: id)}
  def handle_event("cancel_reject", _params, socket), do: {:noreply, assign(socket, reject_id: nil)}

  def handle_event("reject", %{"worker_id" => id, "note" => note}, socket) do
    :ok = Selfie.reject(id, socket.assigns.current_user.id, note)
    {:noreply, socket |> assign(reject_id: nil) |> load_workers() |> put_flash(:info, "Selfie rejected, new one requested")}
  end

  def handle_event("more", %{"id" => id}, socket) do
    worker = Enum.find(socket.assigns.workers, &(&1.id == id))

    case worker && Selfie.older(id, worker.selfies) do
      {:ok, list} -> {:noreply, socket |> update(:older, &Map.put(&1, id, list)) |> sign_links()}
      _ -> {:noreply, put_flash(socket, :error, "Couldn't load older selfies from Cloudflare")}
    end
  end

  @impl true
  def handle_info(:resign, socket) do
    Process.send_after(self(), :resign, @resign_ms)
    {:noreply, sign_links(socket)}
  end

  defp load_workers(socket) do
    socket |> assign(workers: Selfie.workers(socket.assigns.search)) |> sign_links()
  end

  # Signed links for what's on screen: each worker's newest selfie, plus every selfie of the
  # open worker. Made here (not in render) so a re-render doesn't reload every photo.
  defp sign_links(socket) do
    %{workers: workers, open_id: open_id, older: older} = socket.assigns

    keys =
      Enum.flat_map(workers, fn w ->
        if w.id == open_id,
          do: Enum.map(w.selfies ++ Map.get(older, w.id, []), & &1["key"]),
          else: [newest_key(w)]
      end)
      |> Enum.reject(&is_nil/1)

    assign(socket, links: Map.new(keys, &{&1, Selfie.signed_url(&1)}))
  end

  defp newest_key(%{selfies: [newest | _]}), do: newest["key"]
  defp newest_key(_), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-5xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">🤳 Selfies</h1>
      </div>
      <p class="text-sm text-gray-500 mb-6">
        Workers take a selfie in the Pro app before they can go online, so we know who is working.
      </p>

      <div :if={not @bucket?} class="mb-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-800">
        The private photo bucket isn't set (CLOUDFLARE_R2_DELIVERY_BUCKET), so selfies can't be saved.
        Workers who need one can't go online until it is.
      </div>

      <section class="bg-white rounded-xl border border-gray-200 p-5 mb-6">
        <h2 class="font-semibold text-gray-900 mb-1">When is a selfie needed to go online?</h2>
        <p class="text-xs text-amber-700 mb-4">
          Before turning this on: release the new AP and IP builds, then raise ap/ip min version on /a (App updates).
          Old builds can't take a selfie, so those workers would be stuck offline.
        </p>
        <div class="grid sm:grid-cols-3 gap-3">
          <button
            :for={{value, label, about} <- @modes}
            type="button"
            phx-click="set_mode"
            phx-value-mode={value}
            data-confirm={
              value != "off" and @mode["mode"] == "off" &&
                "Every current worker will need a selfie at their next go-online. Continue?"
            }
            class={[
              "text-left rounded-lg border p-3 transition",
              if(@mode["mode"] == value,
                do: "border-blue-500 bg-blue-50 ring-1 ring-blue-500",
                else: "border-gray-200 hover:bg-gray-50"
              )
            ]}
          >
            <div class="font-medium text-gray-900">{label}</div>
            <div class="text-xs text-gray-500 mt-1">{about}</div>
          </button>
        </div>
        <div class="flex flex-wrap items-center justify-between gap-3 mt-4 text-xs text-gray-500">
          <span :if={@mode["at"]}>Changed {format_time(@mode["at"])}</span>
          <span :if={!@mode["at"]}>Never changed (Off)</span>
          <button
            type="button"
            phx-click="warn_workers"
            data-confirm="Send a push to all workers: a selfie check is coming?"
            class="rounded-lg border border-gray-300 px-3 py-1.5 font-medium text-gray-700 hover:bg-gray-50"
          >
            Tell all workers it's coming
          </button>
        </div>
      </section>

      <form phx-change="search" phx-submit="search" class="mb-4">
        <input
          type="search"
          name="q"
          value={@search}
          phx-debounce="300"
          placeholder="Search name, email or phone"
          class="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
        />
      </form>

      <div class="bg-white rounded-xl border border-gray-200 divide-y divide-gray-100">
        <p :if={@workers == []} class="text-center px-4 py-8 text-sm text-gray-400">No workers found.</p>

        <div :for={w <- @workers} id={"w-#{w.id}"}>
          <div class="flex items-center gap-4 px-4 py-3">
            <button type="button" phx-click="toggle" phx-value-id={w.id} class="flex items-center gap-3 flex-1 min-w-0 text-left">
              <.thumb src={w.photo} label="Profile" />
              <.thumb src={@links[newest_key(w)]} label="Selfie" />
              <div class="min-w-0">
                <div class="font-medium text-gray-900 truncate">{name(w)}</div>
                <div class="text-xs text-gray-500 truncate">{w.phone || w.email || "—"}</div>
                <div class="text-xs text-gray-500">
                  {case w.selfies do
                    [newest | _] -> "Selfie " <> format_time(newest["at"])
                    [] -> "No selfie yet"
                  end}
                </div>
              </div>
            </button>
            <div class="flex flex-col items-end gap-1 shrink-0">
              <div class="flex gap-1">
                <span :if={w.is_online} class="rounded-full bg-green-100 px-2 py-0.5 text-xs text-green-800">Online</span>
                <span :if={w.requested_at} class="rounded-full bg-amber-100 px-2 py-0.5 text-xs text-amber-800">
                  Selfie requested
                </span>
                <span :if={rejected?(List.first(w.selfies))} class="rounded-full bg-red-100 px-2 py-0.5 text-xs text-red-800">
                  Rejected
                </span>
              </div>
              <div class="flex gap-2">
                <button
                  type="button"
                  phx-click="ask"
                  phx-value-id={w.id}
                  data-confirm={"Ask #{name(w)} for a new selfie? If they're online and not on an order, they go offline now."}
                  class="rounded-lg border border-gray-300 px-3 py-1 text-xs font-medium text-gray-700 hover:bg-gray-50"
                >
                  Ask for selfie
                </button>
                <button
                  :if={w.selfies != [] and not rejected?(List.first(w.selfies))}
                  type="button"
                  phx-click="start_reject"
                  phx-value-id={w.id}
                  class="rounded-lg border border-red-300 px-3 py-1 text-xs font-medium text-red-700 hover:bg-red-50"
                >
                  Reject
                </button>
              </div>
            </div>
          </div>

          <form
            :if={@reject_id == w.id}
            phx-submit="reject"
            class="flex gap-2 px-4 pb-3"
          >
            <input type="hidden" name="worker_id" value={w.id} />
            <input
              type="text"
              name="note"
              maxlength="200"
              required
              placeholder="Why? (e.g. face not visible, wrong person)"
              class="flex-1 rounded-lg border border-gray-300 px-3 py-1.5 text-sm"
            />
            <button
              type="submit"
              data-confirm="Reject this selfie and ask for a new one?"
              class="rounded-lg bg-red-600 px-3 py-1.5 text-sm font-medium text-white hover:bg-red-700">
              Reject
            </button>
            <button type="button" phx-click="cancel_reject" class="rounded-lg px-3 py-1.5 text-sm text-gray-600 hover:bg-gray-100">
              Cancel
            </button>
          </form>

          <div :if={@open_id == w.id} class="px-4 pb-4">
            <p :if={w.selfies == []} class="text-sm text-gray-400">No selfies yet.</p>
            <div class="grid grid-cols-2 sm:grid-cols-4 lg:grid-cols-6 gap-3">
              <div :for={s <- w.selfies ++ Map.get(@older, w.id, [])} class="text-xs">
                <a href={@links[s["key"]]} target="_blank" rel="noopener" class="block">
                  <img
                    src={@links[s["key"]]}
                    alt="Selfie"
                    class="w-full aspect-square object-cover rounded-lg bg-gray-100"
                  />
                </a>
                <div class="mt-1 text-gray-600">{format_time(s["at"])}</div>
                <div :if={s["used"]} class="text-gray-400">Used to go online</div>
                <div :if={rejected?(s)} class="text-red-700">Rejected: {s["reject_note"]}</div>
              </div>
            </div>
            <button
              :if={length(w.selfies) >= Selfie.keep() and not Map.has_key?(@older, w.id)}
              type="button"
              phx-click="more"
              phx-value-id={w.id}
              class="mt-3 text-sm font-medium text-blue-600 hover:text-blue-800"
            >
              Show older (up to 1 year)
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :src, :string
  attr :label, :string

  defp thumb(assigns) do
    ~H"""
    <div class="w-14 h-14 shrink-0 rounded-lg bg-gray-100 overflow-hidden flex items-center justify-center">
      <img :if={@src} src={@src} alt={@label} class="w-14 h-14 object-cover" />
      <span :if={!@src} class="text-[10px] text-gray-400">{@label}</span>
    </div>
    """
  end

  defp rejected?(%{"rejected_at" => at}) when is_binary(at), do: true
  defp rejected?(_), do: false

  defp name(w) do
    case Enum.reject([w.first_name, w.last_name], &(&1 in [nil, ""])) do
      [] -> w.email || "Unknown"
      parts -> Enum.join(parts, " ")
    end
  end

  defp format_time(nil), do: "—"

  defp format_time(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%b %-d, %Y, %I:%M %p") <> " UTC"
      _ -> "—"
    end
  end
end
