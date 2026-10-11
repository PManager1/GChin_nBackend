defmodule UdoWeb.AdminZoneInterestsLive do
  use UdoWeb, :live_view

  # /admin/zone-interests — copy of the SUS-this page (SUS-this/src/routes/admin/zone-interests/+page.svelte).
  # Rows come from Udo.ZoneInterests (the "notify me" waitlist from the address modal).

  on_mount {UdoWeb.AdminLive, :require_admin}

  @impl true
  def mount(_params, _session, socket) do
    records = Udo.ZoneInterests.list_all()

    {:ok,
     assign(socket,
       page_title: "Zone Interests · Admin",
       records: records,
       points: Enum.filter(records, &located?/1),
       # The browser key (Maps JavaScript only): the server key never goes to a browser.
       maps_key: Application.get_env(:udo, :google_maps_browser_key),
       selected_id: nil
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  # Row click: the map itself is moved by the hook; this only keeps the row highlight.
  @impl true
  def handle_event("select", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, selected_id: if(socket.assigns.selected_id == id, do: nil, else: id))}
  end

  defp located?(r), do: is_number(r.latitude) and is_number(r.longitude) and r.latitude != 0 and r.longitude != 0

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/admin"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">📍 Zone Interests</h1>
      </div>
      <p class="text-sm text-gray-500 mb-6">
        {length(@records)} signup{if length(@records) != 1, do: "s"}
      </p>

      <div
        :if={@points != [] and @maps_key}
        id="zone-map"
        phx-hook=".ZoneMap"
        phx-update="ignore"
        data-key={@maps_key}
        data-points={Jason.encode!(Enum.map(@points, &point/1))}
        class="w-full h-[350px] rounded-xl border border-gray-200 mb-6 bg-gray-100"
      >
      </div>

      <div class="bg-white rounded-xl border border-gray-200 overflow-hidden">
        <div class="overflow-x-auto">
          <table class="w-full text-sm">
            <thead>
              <tr class="bg-gray-50 border-b border-gray-200">
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Email</th>
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Phone</th>
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Zip Code</th>
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Latitude</th>
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Longitude</th>
                <th class="text-left px-4 py-3 font-semibold text-gray-700">Date / Time</th>
              </tr>
            </thead>
            <tbody>
              <tr :if={@records == []}>
                <td colspan="6" class="text-center px-4 py-8 text-gray-400">
                  No zone interests recorded yet.
                </td>
              </tr>
              <tr
                :for={r <- @records}
                id={"zi-#{r.id}"}
                phx-mouseenter={JS.dispatch("zone:hover", to: "#zone-map", detail: %{id: r.id})}
                phx-mouseleave={JS.dispatch("zone:hover", to: "#zone-map", detail: %{id: nil})}
                phx-click={
                  JS.dispatch("zone:select", to: "#zone-map", detail: %{id: r.id})
                  |> JS.push("select", value: %{id: r.id})
                }
                class={[
                  "border-b border-gray-100 transition cursor-pointer",
                  if(@selected_id == r.id, do: "bg-blue-50", else: "hover:bg-gray-50")
                ]}
              >
                <td class="px-4 py-3 text-gray-900">{r.email || "—"}</td>
                <td class="px-4 py-3 text-gray-900">{r.phone || "—"}</td>
                <td class="px-4 py-3 text-gray-900 font-mono">{r.zip_code || "—"}</td>
                <td class="px-4 py-3 text-gray-700 font-mono text-xs">{coord(r.latitude, 6)}</td>
                <td class="px-4 py-3 text-gray-700 font-mono text-xs">{coord(r.longitude, 6)}</td>
                <td class="px-4 py-3 text-gray-700">{format_time(r.inserted_at)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".ZoneMap">
      // Google Maps is loaded once, only when there are pins to show.
      const RED_PIN = "https://maps.google.com/mapfiles/ms/icons/red-dot.png"
      const BLUE_PIN = "https://maps.google.com/mapfiles/ms/icons/blue-dot.png"
      let loading = null

      function loadGoogle(key) {
        if (window.google && window.google.maps) return Promise.resolve(window.google.maps)
        loading = loading || new Promise((resolve, reject) => {
          const js = document.createElement("script")
          js.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(key)}`
          js.async = true
          js.onload = () => resolve(window.google.maps)
          js.onerror = reject
          document.head.appendChild(js)
        })
        return loading
      }

      function infoHtml(p) {
        const div = document.createElement("div")
        div.style.cssText = "font-size:13px;line-height:1.5"
        const strong = document.createElement("strong")
        strong.textContent = p.email || "No email"
        div.append(strong, document.createElement("br"), `Zip: ${p.zip || "—"}`,
          document.createElement("br"), `${p.lat.toFixed(4)}, ${p.lng.toFixed(4)}`,
          document.createElement("br"), p.at ? new Date(p.at).toLocaleString() : "")
        return div
      }

      export default {
        mounted() {
          this.points = JSON.parse(this.el.dataset.points)
          this.markers = {}
          this.hovered = null
          this.selected = null

          this.el.addEventListener("zone:hover", e => { this.hovered = e.detail.id; this.paint() })
          this.el.addEventListener("zone:select", e => this.select(e.detail.id, true))

          loadGoogle(this.el.dataset.key).then(maps => {
            const bounds = new maps.LatLngBounds()
            this.points.forEach(p => bounds.extend({lat: p.lat, lng: p.lng}))
            this.map = new maps.Map(this.el, {zoom: 10, center: bounds.getCenter(), mapTypeId: "roadmap"})
            this.info = new maps.InfoWindow()
            this.points.forEach(p => {
              const marker = new maps.Marker({position: {lat: p.lat, lng: p.lng}, map: this.map, icon: RED_PIN})
              marker.addListener("click", () => this.select(p.id, false))
              this.markers[p.id] = marker
            })
          }).catch(() => {
            this.el.textContent = "The map couldn't be loaded."
          })
        },

        select(id, fromRow) {
          if (fromRow && this.selected === id) { this.selected = null; this.paint(); return }
          this.selected = id
          const marker = this.markers[id]
          const p = this.points.find(x => x.id === id)
          if (marker && p && this.map) {
            if (fromRow) { this.map.panTo(marker.getPosition()); this.map.setZoom(14) }
            this.info.setContent(infoHtml(p))
            this.info.open(this.map, marker)
          }
          this.paint()
        },

        paint() {
          if (!window.google || !window.google.maps) return
          Object.entries(this.markers).forEach(([id, marker]) => {
            const active = id === this.hovered || id === this.selected
            marker.setIcon(active ? BLUE_PIN : RED_PIN)
            marker.setAnimation(active ? window.google.maps.Animation.BOUNCE : null)
          })
        }
      }
    </script>
    """
  end

  defp point(r) do
    %{id: r.id, lat: r.latitude, lng: r.longitude, email: r.email, zip: r.zip_code, at: r.inserted_at}
  end

  defp coord(nil, _), do: "—"
  defp coord(v, digits), do: :erlang.float_to_binary(v * 1.0, decimals: digits)

  defp format_time(nil), do: "—"
  defp format_time(dt), do: Calendar.strftime(dt, "%b %-d, %Y, %I:%M %p") <> " UTC"
end
