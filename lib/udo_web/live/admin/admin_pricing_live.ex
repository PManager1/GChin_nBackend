defmodule UdoWeb.AdminPricingLive do
  use UdoWeb, :live_view
  require Logger

  # /admin/pricing — the grocery prices (Udo.Payments.Checkout.pricing/0): what
  # customers pay and what drivers earn. Restaurants keep fixed prices for now.

  alias Udo.{Geocoding, Payments}
  alias Udo.Payments.Checkout

  on_mount {UdoWeb.AdminLive, :require_admin}

  # {key, label, hint}. The unit comes from the key: *_cents $, *_bps %, *_miles mi.
  @groups [
    {"Delivery fee", "What the customer pays to get it delivered.",
     [
       {"delivery_base_cents", "Base fee", "Every delivery starts here."},
       {"delivery_per_mile_cents", "Per mile", "Store → customer, straight line."},
       {"included_miles", "Miles included", "Per mile starts after these."},
       {"default_miles", "Miles when unknown", "Used before we know the address (cart drawer)."},
       {"max_delivery_cents", "Max delivery fee", "Blank = no cap."},
       {"free_delivery_over_cents", "Free delivery over", "Cart subtotal. Blank = off. Wins over the min below."}
     ]},
    {"Service fee", "What the company charges on every order.",
     [
       {"service_flat_cents", "Flat fee", "Every order."},
       {"service_bps", "Percent of subtotal", "Added to the flat fee."},
       {"service_min_cents", "Min (flat + %)", "Blank = no min."},
       {"service_max_cents", "Max (flat + %)", "Blank = no max."},
       {"customer_per_item_cents", "Per item", "Per unit in the cart, added to the service fee."},
       {"small_order_under_cents", "Small order under", "Cart subtotal. 0 = off."},
       {"small_order_fee_cents", "Small order fee", "Added when the cart is under that."},
       {"min_fees_cents", "Min price per order", "Delivery + service are topped up to this (on the service fee)."}
     ]},
    {"Driver pay", "What the driver earns. The customer's tip goes on top.",
     [
       {"driver_base_cents", "Base pay", "Every order."},
       {"driver_per_item_cents", "Per item", "Per unit picked."},
       {"driver_per_mile_cents", "Per mile", "Store → customer, straight line."},
       {"driver_min_cents", "Min pay", "Base pay is never below this."}
     ]},
    {"Estimates, not charged", "Only used for the money-loss warning below.",
     [
       {"stripe_bps", "Stripe percent", "Of the whole card charge."},
       {"stripe_fixed_cents", "Stripe per charge", "Per card charge."}
     ]}
  ]

  # Driver and customer addresses picked on the map are kept (newest first) in the
  # "personalize" metadata row, under "adminPricing" → "savedPlaces" → who.
  @saved_max 10

  # Subtotal, units, miles: orders checked for a loss when prices are saved.
  @samples [{4_000, 5, 2.0}, {8_000, 15, 5.0}, {15_000, 30, 10.0}]

  @impl true
  def mount(_params, _session, socket) do
    settings = Checkout.pricing()

    {:ok,
     assign(socket,
       page_title: "Pricing · Admin",
       tab: "grocery",
       groups: @groups,
       settings: settings,
       form: Checkout.pricing_form(settings),
       errors: %{},
       sample_losses: losses(settings),
       sample: %{"subtotal" => "40.00", "items" => "10", "miles" => "3", "driver_miles" => "0", "tip" => "5.00"},
       # The map: store, driver and customer spots (%{lat, lng, label}), picked with
       # Google suggestions; the store can also be one of our branches.
       maps_key: Application.get_env(:udo, :google_maps_browser_key),
       branches: Udo.BrandLocations.located_branches(),
       store_choice: "",
       places: %{"store" => nil, "driver" => nil, "customer" => nil},
       queries: %{"store" => "", "driver" => "", "customer" => ""},
       suggestions: %{"store" => [], "driver" => [], "customer" => []},
       legs: %{},
       saved: saved_places(),
       places_session: Ecto.UUID.generate()
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, assign(socket, tab: if(params["tab"] == "restaurants", do: "restaurants", else: "grocery"))}
  end

  @impl true
  def handle_event("change", %{"p" => params}, socket) do
    errors = case Checkout.parse_pricing(params) do
      {:ok, _} -> %{}
      {:error, errors} -> errors
    end

    {:noreply, assign(socket, form: Map.merge(socket.assigns.form, params), errors: errors)}
  end

  def handle_event("save", %{"p" => params}, socket) do
    old = socket.assigns.settings

    case Checkout.update_pricing(params) do
      {:ok, settings} ->
        changed = for {k, v} <- settings, old[k] != v, do: "#{k} #{inspect(old[k])}→#{inspect(v)}"
        Logger.info("[pricing] grocery prices saved by user #{socket.assigns.current_user.id}: #{Enum.join(changed, ", ")}")

        {:noreply,
         socket
         |> assign(settings: settings, form: Checkout.pricing_form(settings), errors: %{}, sample_losses: losses(settings))
         |> put_flash(:info, "Grocery prices saved.")}

      {:error, errors} when is_map(errors) ->
        {:noreply, socket |> assign(form: Map.merge(socket.assigns.form, params), errors: errors) |> put_flash(:error, "Fix the boxes in red. Nothing was saved.")}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't save. Please try again.")}
    end
  end

  def handle_event("sample", %{"sample" => params}, socket) do
    {:noreply, assign(socket, sample: Map.merge(socket.assigns.sample, params))}
  end

  # Store picker: one of our branches, or "other" for any address.
  def handle_event("pick_branch", %{"branch" => id}, socket) do
    place =
      case Enum.find(socket.assigns.branches, &(&1.id == id)) do
        %{lat: lat, lng: lng, label: label, address: address} -> %{lat: lat, lng: lng, label: join_label(label, address)}
        nil -> nil
      end

    {:noreply, socket |> assign(store_choice: id) |> put_place("store", place)}
  end

  # Typing in an address box: Google suggestions (3+ letters), like the address popup.
  def handle_event("loc_search", %{"who" => who, "q" => q}, socket) when who in ~w(store driver customer) do
    suggestions = if String.length(String.trim(q)) < 3, do: [], else: Geocoding.autocomplete(q, socket.assigns.places_session)

    {:noreply,
     assign(socket,
       queries: Map.put(socket.assigns.queries, who, q),
       suggestions: Map.put(socket.assigns.suggestions, who, suggestions)
     )}
  end

  def handle_event("loc_pick", %{"who" => who, "place_id" => place_id, "label" => label}, socket) when who in ~w(store driver customer) do
    result = Geocoding.place_details(place_id, socket.assigns.places_session)
    # A details call ends the Places billing session; the next search starts a new one.
    socket =
      assign(socket,
        places_session: Ecto.UUID.generate(),
        queries: Map.put(socket.assigns.queries, who, label),
        suggestions: Map.put(socket.assigns.suggestions, who, [])
      )

    case result do
      {:ok, place} ->
        place = %{lat: place.lat, lng: place.lng, label: label}
        {:noreply, socket |> save_place(who, place) |> put_place(who, place)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Couldn't find that place. Try another suggestion.")}
    end
  end

  # A saved address: no Google call, its spot is already known.
  def handle_event("saved_pick", %{"who" => who, "label" => label}, socket) when who in ~w(driver customer) do
    case Enum.find(socket.assigns.saved[who], &(&1["label"] == label)) do
      %{"lat" => lat, "lng" => lng} ->
        socket = assign(socket, queries: Map.put(socket.assigns.queries, who, label), suggestions: Map.put(socket.assigns.suggestions, who, []))
        {:noreply, put_place(socket, who, %{lat: lat, lng: lng, label: label})}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("saved_remove", %{"who" => who, "label" => label}, socket) when who in ~w(driver customer) do
    {:noreply, store_saved(socket, who, Enum.reject(socket.assigns.saved[who], &(&1["label"] == label)))}
  end

  def handle_event("loc_clear", %{"who" => who}, socket) when who in ~w(store driver customer) do
    socket = assign(socket, queries: Map.put(socket.assigns.queries, who, ""))
    socket = if who == "store", do: assign(socket, store_choice: ""), else: socket
    {:noreply, put_place(socket, who, nil)}
  end

  # A new spot: road miles for both legs (Google, straight line × 1.3 if it fails),
  # the Miles boxes filled in, and the map redrawn.
  defp put_place(socket, who, place) do
    places = Map.put(socket.assigns.places, who, place)
    legs = %{store_customer: leg(places["store"], places["customer"]), driver_store: leg(places["driver"], places["store"])}

    sample =
      socket.assigns.sample
      |> put_leg_miles("miles", legs.store_customer)
      |> put_leg_miles("driver_miles", legs.driver_store)

    socket
    |> assign(places: places, legs: legs, sample: sample)
    |> push_event("pricing_map", map_payload(places, legs))
  end

  defp saved_places do
    saved = get_in(Udo.Personalize.get(), ["adminPricing", "savedPlaces"]) || %{}
    for who <- ~w(driver customer), into: %{}, do: {who, List.wrap(saved[who])}
  end

  # The store box isn't saved: our stores are already in the list.
  defp save_place(socket, who, %{lat: lat, lng: lng, label: label}) when who in ~w(driver customer) do
    others = Enum.reject(socket.assigns.saved[who], &(&1["label"] == label))
    store_saved(socket, who, Enum.take([%{"label" => label, "lat" => lat, "lng" => lng} | others], @saved_max))
  end

  defp save_place(socket, _who, _place), do: socket

  # Lists replace the old value in Personalize.update/1, so the other box's list is kept.
  defp store_saved(socket, who, list) do
    case Udo.Personalize.update(%{"adminPricing" => %{"savedPlaces" => %{who => list}}}) do
      {:ok, _} -> assign(socket, saved: Map.put(socket.assigns.saved, who, list))
      {:error, _} -> put_flash(socket, :error, "Couldn't save that address.")
    end
  end

  defp leg(%{lat: a, lng: b}, %{lat: c, lng: d}) do
    case Geocoding.road_miles({a, b}, {c, d}, polyline: true) do
      {:ok, %{miles: miles, polyline: line}} -> %{miles: miles, polyline: line, google: true}
      {:error, _} -> %{miles: Checkout.fallback_miles({a, b}, {c, d}), polyline: nil, google: false}
    end
  end

  defp leg(_from, _to), do: nil

  defp put_leg_miles(sample, _key, nil), do: sample
  defp put_leg_miles(sample, key, %{miles: miles}), do: Map.put(sample, key, :erlang.float_to_binary(miles * 1.0, decimals: 2))

  defp map_payload(places, legs) do
    markers =
      for {who, color} <- [{"store", "red"}, {"driver", "blue"}, {"customer", "green"}], place = places[who], place != nil,
          do: %{who: who, color: color, lat: place.lat, lng: place.lng, label: place.label}

    lines = for {_name, %{polyline: line}} <- legs, is_binary(line), do: line
    %{markers: markers, polylines: lines}
  end

  # The form as typed when it's valid (so the preview follows the boxes), else what's saved.
  defp draft(form, settings) do
    case Checkout.parse_pricing(form) do
      {:ok, values} -> Map.merge(settings, values)
      _ -> settings
    end
  end

  @doc false
  # One order priced with `p`, all in cents: what the customer pays before tax, the driver
  # earns and what U-DO keeps after the driver and Stripe's estimated cut. Tax isn't here: it
  # comes from Stripe Tax at checkout, for the customer's address (never a fixed rate).
  def order_quote(p, subtotal, units, miles, tip) do
    f = Checkout.fees(Payments.cents_to_money(subtotal), item_count: units, miles: miles, kind: :grocery, pricing: p)
    delivery = Payments.cents(f.delivery_fee)
    service = Payments.cents(f.service_fee)
    total = subtotal + delivery + service + tip
    driver = Checkout.driver_pay(:grocery, units, miles, p)
    stripe = Checkout.stripe_fee_cents(total, p)

    %{delivery: delivery, service: service, tip: tip, total: total, driver: driver, stripe: stripe,
      keeps: delivery + service - driver - stripe}
  end

  defp losses(p) do
    for {subtotal, units, miles} <- @samples, q = order_quote(p, subtotal, units, miles, 0), q.keeps < 0 do
      "#{units} items, #{miles} mi, $#{Payments.cents_to_money(subtotal)} cart: #{Udo.SiteVariables.company_name()} loses $#{Payments.cents_to_money(-q.keeps)}"
    end
  end

  # Plus the driver's pay with the trip to the store (preview only: real pay is
  # store → customer, since an offer goes to every driver at once).
  defp sample_quote(sample, p) do
    units = to_int(sample["items"])
    miles = to_miles(sample["miles"])
    q = order_quote(p, to_cents(sample["subtotal"]), units, miles, to_cents(sample["tip"]))
    Map.put(q, :driver_with_leg, Checkout.driver_pay(:grocery, units, miles + to_miles(sample["driver_miles"]), p))
  end

  defp to_cents(text) do
    case Decimal.parse(String.trim(to_string(text))) do
      {d, ""} -> if Decimal.negative?(d), do: 0, else: Payments.cents(d)
      _ -> 0
    end
  end

  defp to_int(text) do
    case Integer.parse(String.trim(to_string(text))) do
      {n, ""} when n >= 0 -> n
      _ -> 0
    end
  end

  defp to_miles(text) do
    case Float.parse(String.trim(to_string(text))) do
      {f, ""} when f >= 0 -> f
      _ -> 0.0
    end
  end

  defp unit(key) do
    cond do
      String.ends_with?(key, "_bps") -> "%"
      String.ends_with?(key, "_miles") -> "mi"
      true -> "$"
    end
  end

  defp usd(cents) when cents < 0, do: "-$" <> Payments.cents_to_money(-cents)
  defp usd(cents), do: "$" <> Payments.cents_to_money(cents)

  @impl true
  def render(assigns) do
    assigns = assign(assigns, q: sample_quote(assigns.sample, draft(assigns.form, assigns.settings)))

    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center justify-between gap-3 mb-1">
        <div class="flex items-center gap-3">
          <.link navigate={~p"/admin"} class="text-gray-400 hover:text-gray-600 transition">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
            </svg>
          </.link>
          <h1 class="text-2xl font-bold text-gray-900">💵 Pricing</h1>
        </div>
        <%!-- Submits the prices form below (same as the bottom Save button). --%>
        <button
          :if={@tab == "grocery"}
          id="save-top"
          type="submit"
          form="pricing-form"
          class="px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600"
        >
          Save grocery prices
        </button>
      </div>
      <p class="text-sm text-gray-500 mb-6">What customers pay and what drivers earn.</p>

      <div class="flex gap-2 border-b border-gray-200 mb-6">
        <.link
          :for={{id, label} <- [{"grocery", "Grocery"}, {"restaurants", "Restaurants"}]}
          id={"tab-#{id}"}
          patch={~p"/admin/pricing?tab=#{id}"}
          class={[
            "px-4 py-2 text-sm font-semibold border-b-2 -mb-px",
            @tab == id && "border-orange-500 text-orange-600",
            @tab != id && "border-transparent text-gray-500 hover:text-gray-700"
          ]}
        >
          {label}
        </.link>
      </div>

      <div :if={@tab == "restaurants"} id="restaurants-note" class="rounded-2xl border border-gray-200 bg-white p-6 text-sm text-gray-700">
        Coming soon. Restaurant prices are still $5.00 delivery + $1.50 service.
      </div>

      <div :if={@tab == "grocery"} id="pricing-locations" class="rounded-2xl border border-gray-200 bg-white p-5 mb-6">
        <h2 class="font-semibold text-gray-900">Try it on the map</h2>
        <p class="text-sm text-gray-500 mb-4">
          Pick a store, a driver and a customer. Road miles fill in the Miles boxes in "Try it".
        </p>

        <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div>
            <p class="text-xs font-semibold text-gray-700 mb-1">🏪 Store</p>
            <form id="branch-form" phx-change="pick_branch">
              <select name="branch" class="w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm">
                <option value="" selected={@store_choice == ""}>Pick one of our stores…</option>
                <option :for={b <- @branches} value={b.id} selected={@store_choice == b.id}>{join_label(b.label, b.address)}</option>
                <option value="other" selected={@store_choice == "other"}>Other address…</option>
              </select>
            </form>
            <p :if={@store_choice not in ["", "other"] && @places["store"]} id="store-address" class="mt-1 text-xs text-gray-600">
              📍 {branch_address(@branches, @store_choice)}
            </p>
            <.place_box :if={@store_choice == "other"} who="store" query={@queries["store"]} suggestions={@suggestions["store"]} place={@places["store"]} />
          </div>
          <div>
            <p class="text-xs font-semibold text-gray-700 mb-1">🔵 Driver</p>
            <.place_box who="driver" query={@queries["driver"]} suggestions={@suggestions["driver"]} place={@places["driver"]} saved={@saved["driver"]} />
          </div>
          <div>
            <p class="text-xs font-semibold text-gray-700 mb-1">🟢 Customer</p>
            <.place_box who="customer" query={@queries["customer"]} suggestions={@suggestions["customer"]} place={@places["customer"]} saved={@saved["customer"]} />
          </div>
        </div>

        <div id="pricing-legs" class="mt-3 flex flex-wrap gap-x-6 gap-y-1 text-sm text-gray-700">
          <span :if={@legs[:driver_store]}>
            Driver → store: <strong>{mi(@legs.driver_store)}</strong>
          </span>
          <span :if={@legs[:store_customer]}>
            Store → customer: <strong>{mi(@legs.store_customer)}</strong>
          </span>
        </div>

        <div
          :if={@maps_key}
          id="pricing-map"
          phx-hook=".PricingMap"
          phx-update="ignore"
          data-key={@maps_key}
          class="mt-4 w-full h-[360px] rounded-xl border border-gray-200 bg-gray-100"
        >
        </div>
        <p :if={!@maps_key} id="no-map-note" class="mt-4 text-xs text-gray-500">
          The map is hidden: set GOOGLE_MAPS_BROWSER_KEY (a browser key for Maps JavaScript only).
        </p>
      </div>

      <div :if={@tab == "grocery"} class="grid grid-cols-1 lg:grid-cols-3 gap-6 items-start">
        <form id="pricing-form" phx-change="change" phx-submit="save" class="lg:col-span-2 space-y-6">
          <div class="rounded-xl bg-yellow-50 border border-yellow-200 px-4 py-3 text-sm text-yellow-900 space-y-1">
            <p>Miles are real driving miles from Google (straight line × 1.3 if Google is down).</p>
            <p>Before raising prices, raise the app min versions on /admin. Old apps that would show lower fees are asked to update.</p>
          </div>

          <div :if={@sample_losses != []} id="sample-losses" class="rounded-xl bg-yellow-50 border border-yellow-300 px-4 py-3 text-sm text-yellow-900">
            <p class="font-semibold">These saved prices lose money on some orders:</p>
            <p :for={line <- @sample_losses}>{line}</p>
          </div>

          <div :for={{title, about, fields} <- @groups} class="rounded-2xl border border-gray-200 bg-white p-5">
            <h2 class="font-semibold text-gray-900">{title}</h2>
            <p class="text-sm text-gray-500 mb-4">{about}</p>
            <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <label :for={{key, label, hint} <- fields} class="block text-xs text-gray-600">
                {label} <span class="text-gray-400">({unit(key)})</span>
                <input
                  type="text"
                  inputmode="decimal"
                  name={"p[#{key}]"}
                  value={@form[key]}
                  class={[
                    "mt-1 w-full rounded-lg border bg-white px-3 py-2 text-sm text-gray-900",
                    @errors[key] && "border-red-400",
                    !@errors[key] && "border-gray-200"
                  ]}
                />
                <span :if={@errors[key]} class="block mt-1 text-xs text-red-600">{@errors[key]}</span>
                <span class="block mt-1 text-[11px] text-gray-400">{hint}</span>
              </label>
            </div>
          </div>

          <button type="submit" class="px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600">
            Save grocery prices
          </button>
        </form>

        <div class="rounded-2xl border border-gray-200 bg-white p-5 lg:sticky lg:top-4">
          <h2 class="font-semibold text-gray-900">Try it</h2>
          <p class="text-sm text-gray-500 mb-4">One grocery order, with the prices in the boxes (saved or not).</p>
          <form id="try-form" phx-change="sample" class="grid grid-cols-2 gap-3">
            <label
              :for={{key, label} <- [{"subtotal", "Cart ($)"}, {"items", "Items"}, {"miles", "Miles store → customer"}, {"driver_miles", "Miles driver → store"}, {"tip", "Tip ($)"}]}
              class="block text-xs text-gray-600"
            >
              {label}
              <input type="text" inputmode="decimal" name={"sample[#{key}]"} value={@sample[key]}
                class="mt-1 w-full rounded-lg border border-gray-200 px-3 py-2 text-sm" />
            </label>
          </form>

          <div id="try-result" class="mt-4 space-y-1 text-sm">
            <p class="flex justify-between"><span>Delivery fee</span><span>{usd(@q.delivery)}</span></p>
            <p class="flex justify-between"><span>Service fee</span><span>{usd(@q.service)}</span></p>
            <p class="flex justify-between text-gray-500"><span>Tax</span><span>From Stripe at checkout</span></p>
            <p class="flex justify-between text-gray-500"><span>Tip</span><span>{usd(@q.tip)}</span></p>
            <p class="flex justify-between font-semibold border-t pt-1"><span>Customer pays (before tax)</span><span>{usd(@q.total)}</span></p>
            <p class="flex justify-between pt-3"><span>Driver base pay</span><span>{usd(@q.driver)}</span></p>
            <p class="flex justify-between text-gray-500"><span>Driver total (with tip)</span><span>{usd(@q.driver + @q.tip)}</span></p>
            <p id="driver-with-leg" class="flex justify-between text-gray-500">
              <span>Driver pay with the trip to the store (preview only)</span><span>{usd(@q.driver_with_leg)}</span>
            </p>
            <p class="flex justify-between text-gray-500"><span>Stripe (estimate)</span><span>{usd(@q.stripe)}</span></p>
            <p class={["flex justify-between font-semibold border-t pt-1", @q.keeps < 0 && "text-red-600"]}>
              <span>{Udo.SiteVariables.company_name()} keeps</span><span id="try-keeps">{usd(@q.keeps)}</span>
            </p>
            <p class="text-[11px] text-gray-400">Fees − driver base pay − Stripe. Tax goes to the state, the tip to the driver.</p>
            <p :if={@q.keeps < 0} id="loss-warning" class="mt-2 rounded-lg bg-red-50 px-3 py-2 text-sm font-semibold text-red-700">
              {Udo.SiteVariables.company_name()} loses money on this order.
            </p>
          </div>
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".PricingMap">
      // Google Maps (browser key) loads once. The server sends markers and route
      // lines with push_event("pricing_map", ...).
      // The store is a red pin with a white shop front (awning, wall, door).
      const STORE_SVG = `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="44" viewBox="0 0 36 44">
        <path d="M18 0C8 0 0 8 0 18c0 13 18 26 18 26s18-13 18-26C36 8 28 0 18 0z" fill="#dc2626" stroke="#fff" stroke-width="1.5"/>
        <path d="M8 9h20l2 6H6z" fill="#fff"/>
        <path d="M9 16h18v10H9z" fill="#fff"/>
        <path d="M16 19h4v7h-4z" fill="#dc2626"/>
      </svg>`
      const PINS = {
        red: "https://maps.google.com/mapfiles/ms/icons/red-dot.png",
        blue: "https://maps.google.com/mapfiles/ms/icons/blue-dot.png",
        green: "https://maps.google.com/mapfiles/ms/icons/green-dot.png"
      }
      let loading = null

      function loadGoogle(key) {
        if (window.google && window.google.maps && window.google.maps.geometry) return Promise.resolve(window.google.maps)
        loading = loading || new Promise((resolve, reject) => {
          const js = document.createElement("script")
          js.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(key)}&libraries=geometry`
          js.async = true
          js.onload = () => resolve(window.google.maps)
          js.onerror = reject
          document.head.appendChild(js)
        })
        return loading
      }

      export default {
        mounted() {
          this.drawn = []
          this.handleEvent("pricing_map", data => { this.data = data; this.paint() })
          loadGoogle(this.el.dataset.key).then(maps => {
            this.maps = maps
            this.map = new maps.Map(this.el, {zoom: 11, center: {lat: 38.9072, lng: -77.0369}, mapTypeId: "roadmap"})
            this.paint()
          }).catch(() => { this.el.textContent = "The map couldn't be loaded." })
        },

        paint() {
          if (!this.map || !this.data) return
          const maps = this.maps
          this.drawn.forEach(d => d.setMap(null))
          this.drawn = []
          const bounds = new maps.LatLngBounds()

          this.data.markers.forEach(m => {
            const pos = {lat: m.lat, lng: m.lng}
            const icon = m.who === "store"
              ? {url: "data:image/svg+xml;charset=UTF-8," + encodeURIComponent(STORE_SVG), scaledSize: new maps.Size(36, 44), anchor: new maps.Point(18, 44)}
              : PINS[m.color]
            this.drawn.push(new maps.Marker({position: pos, map: this.map, icon, title: m.label}))
            bounds.extend(pos)
          })

          this.data.polylines.forEach(line => {
            const path = maps.geometry.encoding.decodePath(line)
            this.drawn.push(new maps.Polyline({path, map: this.map, strokeColor: "#f97316", strokeWeight: 4}))
            path.forEach(p => bounds.extend(p))
          })

          if (this.data.markers.length === 1) { this.map.setCenter(bounds.getCenter()); this.map.setZoom(14) }
          else if (this.data.markers.length > 1) this.map.fitBounds(bounds, 40)
        }
      }
    </script>
    """
  end

  attr :who, :string, required: true
  attr :query, :string, default: ""
  attr :suggestions, :list, default: []
  attr :place, :map, default: nil
  attr :saved, :list, default: []

  # An address box with Google suggestions (server-side, like the address popup).
  defp place_box(assigns) do
    ~H"""
    <div class="relative mt-1">
      <form id={"loc-#{@who}"} phx-change="loc_search" phx-submit="loc_search" class="flex gap-1">
        <input type="hidden" name="who" value={@who} />
        <input
          type="text"
          name="q"
          value={@query}
          phx-debounce="300"
          autocomplete="off"
          placeholder="Type an address…"
          class={["w-full rounded-lg border bg-white px-3 py-2 text-sm", @place && "border-green-400", !@place && "border-gray-200"]}
        />
        <button :if={@query != ""} type="button" phx-click="loc_clear" phx-value-who={@who} class="px-2 text-gray-400 hover:text-gray-600" aria-label="Clear">✕</button>
      </form>
      <div :if={@suggestions != []} id={"suggest-#{@who}"} class="absolute z-10 mt-1 w-full rounded-lg border border-gray-200 bg-white shadow-lg">
        <button
          :for={s <- @suggestions}
          type="button"
          phx-click="loc_pick"
          phx-value-who={@who}
          phx-value-place_id={s.place_id}
          phx-value-label={s.description}
          class="block w-full px-3 py-2 text-left text-sm text-gray-800 hover:bg-orange-50"
        >
          {s.description}
        </button>
      </div>
      <div :if={@saved != []} id={"saved-#{@who}"} class="mt-2 space-y-1">
        <p class="text-[11px] text-gray-400">Saved</p>
        <div :for={s <- @saved} class="flex items-center gap-1 rounded-lg bg-gray-50 text-xs text-gray-700">
          <button type="button" phx-click="saved_pick" phx-value-who={@who} phx-value-label={s["label"]} class="flex-1 truncate px-2 py-1 text-left hover:text-orange-600" title={s["label"]}>
            {s["label"]}
          </button>
          <button type="button" phx-click="saved_remove" phx-value-who={@who} phx-value-label={s["label"]} class="px-2 py-1 text-gray-400 hover:text-red-600" aria-label="Remove">✕</button>
        </div>
      </div>
    </div>
    """
  end

  defp join_label(label, ""), do: label
  defp join_label(label, address), do: "#{label} — #{address}"

  defp branch_address(branches, id) do
    case Enum.find(branches, &(&1.id == id)) do
      %{address: address} when address != "" -> address
      %{lat: lat, lng: lng} -> "#{Float.round(lat, 5)}, #{Float.round(lng, 5)} (no street address saved)"
      nil -> ""
    end
  end

  defp mi(%{miles: miles, google: google}),
    do: :erlang.float_to_binary(miles * 1.0, decimals: 1) <> " mi" <> if(google, do: " (road)", else: " (straight × 1.3)")
end
