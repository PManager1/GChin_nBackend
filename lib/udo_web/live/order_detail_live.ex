defmodule UdoWeb.OrderDetailLive do
  @moduledoc """
  One of the customer's orders, with the shopper's delivery path on a map.

  The map is lazy: nothing about tracking is read, and Mapbox isn't loaded,
  until "View tracking map" is clicked. While the order is out for delivery the
  path keeps growing live (`Udo.Tracking`).
  """
  use UdoWeb, :live_view

  alias Udo.{Orders, Tracking}
  alias UdoWeb.OrderLive

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns[:current_user]

    case user && Orders.get_user_order(user.id, id) do
      nil ->
        {:ok, socket |> put_flash(:error, "Order not found") |> push_navigate(to: ~p"/orders")}

      order ->
        {:ok,
         assign(socket,
           page_title: "Order #{order.order_number} · #{Udo.SiteVariables.company_name()}",
           order: order,
           map_open: false,
           path: [],
           tracking_subscribed?: false,
           tracking_ended: nil,
           live_point?: false,
           mapbox_token: Application.get_env(:udo, :mapbox_public_token),
           full_bleed: true
         ), layout: {UdoWeb.Layouts, :app}}
    end
  end

  @impl true
  def handle_event("toggle_map", _params, %{assigns: %{map_open: true}} = socket) do
    {:noreply, assign(socket, map_open: false)}
  end

  def handle_event("toggle_map", _params, socket) do
    order = socket.assigns.order

    # Subscribe once: reopening the map must not double every point.
    socket =
      if Tracking.tracked?(order.status) and not socket.assigns.tracking_subscribed? do
        Tracking.subscribe(order.id)
        assign(socket, tracking_subscribed?: true)
      else
        socket
      end

    {:noreply, assign(socket, map_open: true, path: Tracking.list_path(order.id))}
  end

  @impl true
  def handle_info({:worker_location, point}, socket) do
    socket =
      if socket.assigns.map_open,
        do: socket |> assign(live_point?: true) |> push_event("tracking:point", Map.take(point, [:lat, :lng, :at])),
        else: socket

    {:noreply, socket}
  end

  def handle_info({:tracking_ended, reason}, socket) do
    {:noreply, assign(socket, tracking_ended: reason)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50">
      <div class="max-w-3xl mx-auto px-4 sm:px-6 py-8 space-y-4">
        <.link navigate={~p"/orders"} class="text-sm font-semibold text-orange-600 hover:text-orange-700">
          ← Your orders
        </.link>

        <div class="bg-white rounded-2xl shadow-sm border border-gray-200 p-4 sm:p-6">
          <div class="flex items-center justify-between gap-4">
            <div class="min-w-0">
              <p class="font-semibold text-gray-900 truncate">{@order.brand_name || "Store"}</p>
              <p class="text-sm text-gray-500">{@order.order_number}</p>
            </div>
            <span class={["px-3 py-1 rounded-full text-xs font-semibold", OrderLive.status_color(@order.status)]}>
              {Udo.Orders.Status.label(@order.status)}
            </span>
          </div>

          <ul class="mt-4 divide-y divide-gray-100">
            <li :for={item <- @order.items_snapshot || []} class="flex justify-between py-2 text-sm">
              <span class="min-w-0 break-words text-gray-800">{item["qty"] || 1} × {item["name"] || "Item"}</span>
            </li>
          </ul>

          <div class="mt-4 pt-4 border-t border-gray-100 flex justify-between font-semibold text-gray-900">
            <span>Total</span>
            <span>${OrderLive.to_money(@order.total_amount)}</span>
          </div>
        </div>

        <OrderLive.delivery_proof order={@order} />

        <div class="bg-white rounded-2xl shadow-sm border border-gray-200 overflow-hidden">
          <button
            id="toggle-tracking-map"
            type="button"
            phx-click="toggle_map"
            class="w-full flex items-center justify-between px-6 py-4 text-sm font-semibold text-gray-900 hover:bg-gray-50"
          >
            <span>{if @map_open, do: "Hide tracking map", else: "View tracking map"}</span>
            <span class="text-gray-400">{if @map_open, do: "▲", else: "▼"}</span>
          </button>

          <div :if={@map_open} class="px-6 pb-6">
            <p :if={@tracking_ended} class="mb-3 text-sm text-gray-600">{ended_label(@tracking_ended)}</p>
            <%= cond do %>
              <% is_nil(@mapbox_token) -> %>
                <p class="text-sm text-gray-500">The map isn't configured yet.</p>
              <% @path == [] and not Tracking.tracked?(@order.status) -> %>
                <p class="text-sm text-gray-500">No tracking data for this order yet.</p>
              <% true -> %>
                <p :if={@path == [] and not @live_point?} class="mb-3 text-sm text-gray-500">
                  Waiting for the shopper's first location…
                </p>
                <div
                   id={"tracking-map-#{@order.id}"}
                  phx-hook=".TrackingMap"
                  phx-update="ignore"
                  data-path={Jason.encode!(@path)}
                  data-token={@mapbox_token}
                  class="h-80 w-full rounded-xl bg-gray-100"
                >
                </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".TrackingMap">
      // Mapbox GL is loaded only when the map is first opened.
      const MAPBOX = "https://api.mapbox.com/mapbox-gl-js/v3.6.0/mapbox-gl"
      let loading = null

      function loadMapbox() {
        if (window.mapboxgl) return Promise.resolve(window.mapboxgl)
        loading = loading || new Promise((resolve, reject) => {
          const css = document.createElement("link")
          css.rel = "stylesheet"
          css.href = MAPBOX + ".css"
          document.head.appendChild(css)
          const js = document.createElement("script")
          js.src = MAPBOX + ".js"
          js.onload = () => resolve(window.mapboxgl)
          js.onerror = reject
          document.head.appendChild(js)
        })
        return loading
      }

      export default {
        mounted() {
          this.coords = JSON.parse(this.el.dataset.path).map(p => [p.lng, p.lat])
          this.seen = new Set()
          this.handleEvent("tracking:point", p => {
            if (this.seen.has(p.at)) return
            this.seen.add(p.at)
            this.coords.push([p.lng, p.lat])
            this.redraw(true)
          })

          loadMapbox().then(mapboxgl => {
            mapboxgl.accessToken = this.el.dataset.token
            this.map = new mapboxgl.Map({
              container: this.el,
              style: "mapbox://styles/mapbox/streets-v12",
              center: this.coords[0] || [-77.0369, 38.9072],
              zoom: 13
            })
            this.start = new mapboxgl.Marker({color: "#16a34a"})
            this.end = new mapboxgl.Marker({color: "#f97316"})
            this.map.on("load", () => {
              this.map.addSource("path", {type: "geojson", data: this.line()})
              this.map.addLayer({
                id: "path", type: "line", source: "path",
                layout: {"line-join": "round", "line-cap": "round"},
                paint: {"line-color": "#000000", "line-width": 4}
              })
              this.redraw(false)
              this.fit()
            })
          }).catch((err) => {
            console.error("Tracking map failed:", err)
            this.el.textContent = "The map couldn't be loaded."
          })
        },

        line() {
          return {type: "Feature", geometry: {type: "LineString", coordinates: this.coords}}
        },

        redraw(follow) {
          if (!this.map || !this.map.getSource("path")) return
          this.map.getSource("path").setData(this.line())
          if (this.coords.length === 0) return
          this.start.setLngLat(this.coords[0]).addTo(this.map)
          this.end.setLngLat(this.coords[this.coords.length - 1]).addTo(this.map)
          if (follow) this.map.easeTo({center: this.coords[this.coords.length - 1]})
        },

        fit() {
          if (this.coords.length < 2) return
          const bounds = this.coords.reduce(
            (b, c) => b.extend(c),
            new window.mapboxgl.LngLatBounds(this.coords[0], this.coords[0])
          )
          this.map.fitBounds(bounds, {padding: 40, maxZoom: 16, duration: 0})
        },

        destroyed() {
          if (this.map) this.map.remove()
        }
      }
    </script>
    """
  end

  defp ended_label("completed"), do: "Delivered. This is the full path."
  defp ended_label("cancelled"), do: "This order was cancelled."
  defp ended_label(_), do: "Live tracking stopped."
end
