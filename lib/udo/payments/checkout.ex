defmodule Udo.Payments.Checkout do
  @moduledoc """
  Paying for an order, the same for the iOS app and the web:

    1. `start/2`: the server prices the order (`price/1`, fees from `fees/2`,
       never the app's) and holds
       `hold_cents(total)` on a new payment intent. The client confirms the
       card with Stripe (PaymentSheet / Payment Element).
    2. `place_order/3`: the order is created only when that intent is held
       (`requires_capture`), belongs to the caller, and holds exactly
       `hold_cents` of the same server price. One order per intent: repeating
       the call returns the same order. If the order is refused (zone check,
       validation, mismatch) the hold is released right away.

  `attrs` are order attrs with string keys and `items_snapshot` lines
  (`Udo.Picking.Items.new_line/2`), as built for `Udo.Orders.create_order/3`.

  Tax comes from Stripe Tax (`Udo.Payments.calculate_tax/3`). The customer sees it first
  (`quote/3`: the web page and `POST /api/v1/payments/quote`), and the hold must say which tax
  it showed (`shown_tax_cents`): a build that sends none (it worked tax out on the phone) is
  asked to update, a different number gets the new price (`{:price_changed, price}`). The hold
  carries the tax (`tax_source`, `tax_cents`, `tax_calc`, `tax_ship`) and the order is placed
  with exactly that tax. No Stripe answer, no hold and no order: there is no fallback rate. A
  hold without readable tax on it (made before Stripe Tax) is refused and released.

  While checkout is paused (`Udo.Payments.Tax.paused?/0`) quotes, holds and orders are refused
  with `:paused` (an order's existing hold is released).
  """

  require Logger

  alias Udo.{Addresses, Carts, Geocoding, Metadata, Money, Orders, Payments, Repo}
  alias Udo.Orders.Order

  ## Pricing
  #
  # Grocery stores (`Udo.Brands.grocery_pricing?/1`) are priced by the settings an
  # admin edits on /a/pricing. Everything else (restaurants, other brand types,
  # an unknown brand) keeps the fixed prices below. Money is whole cents.

  @fixed_delivery_cents 500
  @fixed_service_cents 150
  @fixed_driver_base_cents 700
  @fixed_driver_per_item_cents 50

  # One `metadata` row with a fixed id, so older "rateCard" rows are never touched.
  # Restaurants will get their own "restaurant_pricing" row.
  @pricing_type "rateCard"
  @pricing_id "grocery_pricing"

  # Defaults are today's prices, so nothing changes until an admin saves.
  # nil means "off" (no cap, no free delivery, no min/max).
  @pricing_defaults %{
    "delivery_base_cents" => 500,
    "delivery_per_mile_cents" => 0,
    "included_miles" => 0,
    "default_miles" => 3,
    "max_delivery_cents" => nil,
    "free_delivery_over_cents" => nil,
    "service_flat_cents" => 150,
    "service_bps" => 0,
    "service_min_cents" => nil,
    "service_max_cents" => nil,
    "customer_per_item_cents" => 0,
    "small_order_under_cents" => 0,
    "small_order_fee_cents" => 0,
    "min_fees_cents" => 0,
    "driver_base_cents" => 700,
    "driver_per_item_cents" => 50,
    "driver_per_mile_cents" => 0,
    "driver_min_cents" => 0,
    "stripe_bps" => 290,
    "stripe_fixed_cents" => 30
  }

  # A blank box saves nil ("off") for these, never 0.
  @optional_keys ~w(max_delivery_cents free_delivery_over_cents service_min_cents service_max_cents)

  def pricing_keys, do: Map.keys(@pricing_defaults)
  def pricing_defaults, do: @pricing_defaults
  def optional_pricing_key?(key), do: key in @optional_keys

  @doc "The grocery settings, defaults filled in."
  def pricing do
    data = (pricing_row() || %{data: %{}}).data || %{}
    Map.new(@pricing_defaults, fn {key, default} -> {key, Map.get(data, key, default)} end)
  end

  defp pricing_row, do: Repo.get(Metadata, @pricing_id)

  @doc """
  Saves the /a/pricing form. Values are what the admin types: dollars for
  `*_cents`, percent for `*_bps`, miles for `*_miles`. Returns `{:ok, settings}`
  or `{:error, %{key => reason}}`; nothing is saved when any value is wrong.
  """
  def update_pricing(params) when is_map(params) do
    case parse_pricing(params) do
      {:ok, values} ->
        result =
          case pricing_row() do
            nil ->
              %Metadata{} |> Metadata.changeset(%{id: @pricing_id, type: @pricing_type, data: values}) |> Repo.insert()

            row ->
              row |> Metadata.changeset(%{data: Map.merge(row.data || %{}, values)}) |> Repo.update()
          end

        with {:ok, _} <- result, do: {:ok, pricing()}

      error ->
        error
    end
  end

  @doc "Form values → settings (`{:ok, map}`), or `{:error, %{key => reason}}`. Keys not given keep their value."
  def parse_pricing(params) do
    {values, errors} =
      Enum.reduce(Map.take(params, pricing_keys()), {%{}, %{}}, fn {key, raw}, {values, errors} ->
        case parse_value(key, raw |> to_string() |> String.replace(["$", "%", ","], "") |> String.trim()) do
          {:ok, value} -> {Map.put(values, key, value), errors}
          {:error, reason} -> {values, Map.put(errors, key, reason)}
        end
      end)

    if errors == %{}, do: {:ok, values}, else: {:error, errors}
  end

  defp parse_value(key, "") do
    if key in @optional_keys, do: {:ok, nil}, else: {:error, "enter a number"}
  end

  defp parse_value(key, text) do
    case Decimal.parse(text) do
      {number, ""} ->
        cond do
          Decimal.negative?(number) -> {:error, "can't be below 0"}
          String.ends_with?(key, "_bps") and Decimal.gt?(number, 100) -> {:error, "max 100%"}
          String.ends_with?(key, "_miles") and Decimal.gt?(number, 100) -> {:error, "max 100 miles"}
          String.ends_with?(key, "_cents") and Decimal.gt?(number, 1000) -> {:error, "max $1,000"}
          String.ends_with?(key, "_miles") -> {:ok, Decimal.to_float(number)}
          # Dollars and percent are both stored × 100: cents and basis points.
          true -> {:ok, number |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()}
        end

      _ ->
        {:error, "enter a number"}
    end
  end

  @doc "Settings → what the form shows (dollars, percent, miles; blank for nil)."
  def pricing_form(settings) do
    Map.new(settings, fn
      {key, nil} -> {key, ""}
      {key, value} -> {key, form_value(key, value)}
    end)
  end

  defp form_value(key, value) do
    cond do
      String.ends_with?(key, "_miles") -> to_string(value)
      String.ends_with?(key, "_bps") -> value |> Decimal.new() |> Decimal.div(100) |> Decimal.normalize() |> Decimal.to_string(:normal)
      true -> Payments.cents_to_money(value)
    end
  end

  @doc """
  Which prices an order gets, from its brand's `brand_type`: `:grocery` for
  `Udo.Brands.grocery_pricing?/1` types, `:fixed` for everything else, a missing
  brand included (the safe side).
  """
  def pricing_kind(brand_id) when is_binary(brand_id) and brand_id != "" do
    case Repo.get(Udo.Brands.Brand, brand_id) do
      %{brand_type: type} -> if Udo.Brands.grocery_pricing?(type), do: :grocery, else: :fixed
      nil -> :fixed
    end
  end

  def pricing_kind(_brand_id), do: :fixed

  # When Google can't give road miles, the straight line is stretched by this much.
  @straight_line_factor 1.3

  @doc """
  Driving miles from the store's branch nearest the customer
  (`Udo.Orders.pickup_location/1`) to `delivery` (`"latitude"`/`"longitude"`), from
  Google (`Udo.Geocoding.road_miles/3`); straight line × 1.3 when Google fails.
  nil when either point is unknown. One Google call: callers work it out once per
  checkout and carry the number (hold metadata, then `delivery_address["road_miles"]`).
  """
  def delivery_miles(brand_id, delivery) do
    with true <- is_binary(brand_id) and brand_id != "",
         {_, _} = to <- Orders.delivery_point(delivery),
         %{latitude: lat, longitude: lng} = store <- Orders.pickup_location(%Order{brand_id: brand_id, delivery_address: delivery}) do
      road_or_straight({lat, lng}, to, fn -> Orders.exact_miles(store, to) end)
    else
      _ -> nil
    end
  end

  @doc "Road miles between two `{lat, lng}` points, or straight line × 1.3 when Google fails."
  def road_or_straight(from, to, straight \\ nil) do
    case Geocoding.road_miles(from, to) do
      {:ok, %{miles: miles}} ->
        miles

      {:error, _reason} ->
        Logger.warning("[pricing] road miles unavailable, using straight line × #{@straight_line_factor}")
        if(straight, do: straight.(), else: straight_miles(from, to)) * @straight_line_factor
    end
  end

  @doc "The fallback when Google has no road miles: straight line × 1.3."
  def fallback_miles(from, to), do: straight_miles(from, to) * @straight_line_factor

  defp straight_miles({lat1, lng1}, {lat2, lng2}), do: Udo.Geofencing.haversine_miles(lat1, lng1, lat2, lng2) * 1.0

  @doc """
  The one place fees come from: cart drawer, checkout page, cart API, order and hold.
  Fees only: tax needs an address and comes from Stripe (`price/2`).

  Options: `item_count` (no items, no fees), `mode` ("delivery" or "pickup"; pickup
  has no delivery fee), `brand_id` (picks grocery or fixed prices, `pricing_kind/1`),
  and `miles` (store → customer; grocery uses `default_miles` when nil).
  `kind` and `pricing` override the brand and the saved settings (the admin preview).

  Grocery rules, in order:
    1. Delivery = base + per mile × miles past the included ones, then the cap.
    2. Free delivery over $X wins: delivery is $0 and is never topped back up.
    3. Service = flat + % of subtotal (clamped by min/max) + per item + small-order fee.
    4. Min fees per order: the service fee is topped up until delivery + service
       reaches it (with free delivery or pickup, that's the service fee alone).
  """
  def fees(subtotal, opts \\ []) do
    units = Keyword.get(opts, :item_count, 0)
    pickup = to_string(Keyword.get(opts, :mode, "delivery")) == "pickup"

    {delivery, service} =
      cond do
        units <= 0 ->
          {0, 0}

        Keyword.get_lazy(opts, :kind, fn -> pricing_kind(opts[:brand_id]) end) == :grocery ->
          grocery_fees(Keyword.get_lazy(opts, :pricing, &pricing/0), Payments.cents(subtotal), units, pickup, opts[:miles])

        true ->
          {if(pickup, do: 0, else: @fixed_delivery_cents), @fixed_service_cents}
      end

    %{delivery_fee: money(delivery), service_fee: money(service)}
  end

  defp grocery_fees(p, subtotal, units, pickup, miles) do
    miles = miles || p["default_miles"]

    delivery =
      cond do
        pickup -> 0
        p["free_delivery_over_cents"] && subtotal >= p["free_delivery_over_cents"] -> 0
        true -> cap(p["delivery_base_cents"] + round(p["delivery_per_mile_cents"] * max(miles - p["included_miles"], 0)), p["max_delivery_cents"])
      end

    percent = round(subtotal * p["service_bps"] / 10_000)
    small = if subtotal < p["small_order_under_cents"], do: p["small_order_fee_cents"], else: 0

    service =
      (p["service_flat_cents"] + percent)
      |> max(p["service_min_cents"] || 0)
      |> cap(p["service_max_cents"])
      |> Kernel.+(p["customer_per_item_cents"] * units + small)

    {delivery, service + max(p["min_fees_cents"] - delivery - service, 0)}
  end

  defp cap(cents, nil), do: cents
  defp cap(cents, max), do: min(cents, max)

  @doc """
  Driver base pay in cents (the tip goes on top). `:fixed`: $7.00 + $0.50 per unit.
  `:grocery`: base + per item + per mile (`default_miles` when nil), at least the min.
  """
  def driver_pay(kind, units, miles, p \\ nil)

  def driver_pay(:grocery, units, miles, p) do
    p = p || pricing()
    pay = p["driver_base_cents"] + p["driver_per_item_cents"] * units + round(p["driver_per_mile_cents"] * (miles || p["default_miles"]))
    max(pay, p["driver_min_cents"])
  end

  def driver_pay(_kind, units, _miles, _p), do: @fixed_driver_base_cents + @fixed_driver_per_item_cents * units

  @doc "Stripe's estimated cut of a card charge of `total_cents` (for the /a/pricing warning only)."
  def stripe_fee_cents(total_cents, p), do: round(total_cents * p["stripe_bps"] / 10_000) + p["stripe_fixed_cents"]

  defp money(cents), do: cents |> Decimal.new() |> Decimal.div(100) |> Money.round()

  @doc """
  Server price: subtotal from the lines, fees always from `fees/2` (fees the app sent are
  never charged), tax from `Udo.Payments.calculate_tax/3`, tip as sent. Grocery miles are the
  server's `delivery_address["road_miles"]`, set once per checkout by `start/4` and carried to
  the order through the hold (any value the client sent is dropped first).

  Options: `user_id` (whose address the order is taxed at, and the tax cache), `tax` (the tax
  the hold was made with: no new calculation).

  `{:ok, %{subtotal, tax, delivery_fee, service_fee, total, tax_result}}`, or
  `{:error, :no_address | :bad_address | :nothing_to_tax | :tax_unavailable}`.
  """
  def price(attrs, opts \\ []) do
    lines = attrs["items_snapshot"] || []
    subtotal = lines |> Enum.map(& &1["line_total"]) |> Money.sum()
    kind = pricing_kind(attrs["brand_id"])
    miles = if kind == :grocery, do: road_miles_of(attrs)

    f =
      fees(subtotal,
        item_count: lines |> Enum.map(&(&1["qty"] || 0)) |> Enum.sum(),
        mode: attrs["delivery_mode"],
        kind: kind,
        miles: miles
      )

    with {:ok, tax_result} <- order_tax(attrs, Payments.tax_lines(lines, f, kind), opts) do
      tax = tax_result.tax_cents |> Payments.cents_to_money() |> Money.new()
      total = Money.sum([subtotal, tax, f.delivery_fee, f.service_fee, attrs["tip"]])

      {:ok, %{subtotal: subtotal, tax: tax, delivery_fee: f.delivery_fee, service_fee: f.service_fee, total: total,
              tax_result: tax_result}}
    end
  end

  # The hold's tax is the order's tax: placing never asks Stripe again. A hold with the quote's
  # signed answer (`tax_quote`) for exactly this request reuses it: no second billed call, even
  # when the quote was answered by another server.
  defp order_tax(attrs, request, opts) do
    case opts[:tax] do
      %{} = held ->
        {:ok, held}

      nil ->
        address = tax_address(opts[:user_id], attrs)

        case quoted_tax(attrs["tax_quote"], opts[:user_id], request, address) do
          {:ok, tax} ->
            {:ok, Map.put(tax, :address, address)}

          :none ->
            with {:ok, tax} <- Payments.calculate_tax(request, address, user_id: opts[:user_id], limit: opts[:limit]),
                 do: {:ok, Map.put(tax, :address, address)}
        end
    end
  end

  @quote_salt "tax_quote"
  @quote_max_age_s 600

  @doc false
  # The quote's answer, signed by the server: only this server can make one, and it says which
  # user, which exact Stripe request (lines, fees, address) and which calculation.
  def sign_quote(user_id, %{tax_result: tax} = price, attrs) do
    address = tax_address(user_id, attrs)
    lines = attrs["items_snapshot"] || []

    request =
      Payments.tax_lines(lines, %{delivery_fee: price.delivery_fee, service_fee: price.service_fee}, pricing_kind(attrs["brand_id"]))

    Phoenix.Token.sign(UdoWeb.Endpoint, @quote_salt, %{
      "u" => to_string(user_id),
      "h" => quote_hash(request, address),
      "t" => Map.take(tax, [:tax_cents, :shipping_tax_cents, :calculation_id, :expires_at])
    })
  end

  defp quoted_tax(token, user_id, request, address) when is_binary(token) and token != "" do
    with {:ok, %{"u" => u, "h" => h, "t" => %{calculation_id: "taxcalc_" <> _} = tax}} <-
           Phoenix.Token.verify(UdoWeb.Endpoint, @quote_salt, token, max_age: @quote_max_age_s),
         true <- u == to_string(user_id) and h == quote_hash(request, address) do
      {:ok, Map.put(tax, :breakdown, [])}
    else
      _ -> :none
    end
  end

  defp quoted_tax(_token, _user_id, _request, _address), do: :none

  defp quote_hash(_request, nil), do: nil

  defp quote_hash(request, address) do
    case Payments.tax_behavior(address) do
      {:ok, behavior} ->
        Payments.tax_request_hash(%{lines: request.lines, shipping: request[:shipping], address: address, tax_behavior: behavior})

      _ ->
        nil
    end
  end

  @doc """
  Where an order is taxed, as Stripe Tax wants it (`Udo.Addresses.tax_address/1`): the store
  branch for pickup; else the saved address the order goes to (the one picked, or the default,
  as `Udo.Orders.create_order/3` resolves it), else the text an old app build sent. nil when unknown.
  """
  def tax_address(user_id, attrs) do
    if to_string(attrs["delivery_mode"]) == "pickup" do
      branch = Orders.pickup_location(%Order{brand_id: attrs["brand_id"], delivery_address: attrs["delivery_address"]})
      branch && Addresses.tax_address(branch)
    else
      case saved_address(user_id, attrs) do
        %Udo.Address{} = address -> Addresses.add_missing_zip(address).display |> Addresses.tax_address()
        nil -> attrs["delivery_address"] |> Orders.full_address() |> Addresses.tax_address()
      end
    end
  end

  @doc """
  Stripe's tax for an order as it is picked now (`items` with their final money,
  `Udo.Picking.Totals.final_lines/1`): always a fresh calculation, never the cache, at the
  address the order was taxed at when it was placed. Orders placed before Stripe Tax are taxed
  at their delivery address. A mock order is its stubbed $0 (no Stripe call).

  `{:ok, %{tax_cents, calculation_id, expires_at, ...}}` or an error from `calculate_tax/3`.
  """
  def final_tax(order, items, opts \\ [])

  def final_tax(%Order{tax_details: %{"source" => "mock"}}, _items, _opts),
    do: {:ok, %{tax_cents: 0, shipping_tax_cents: 0, calculation_id: nil, expires_at: nil, breakdown: []}}

  # `opts[:address]`: the admin's checked tax address instead of the order's; `opts[:limit]`: its call limit.
  def final_tax(%Order{} = order, items, opts) do
    fees = %{delivery_fee: order.delivery_fee, service_fee: order.service_fee}
    request = Payments.tax_lines(items, fees, pricing_kind(order.brand_id))
    Payments.calculate_tax(request, opts[:address] || order_tax_address(order), cache: false, limit: opts[:limit])
  end

  defp order_tax_address(%Order{tax_details: %{"address" => %{} = saved}}) do
    for {key, value} <- saved, key in ~w(line1 city state postal_code country), into: %{}, do: {String.to_existing_atom(key), value}
  end

  defp order_tax_address(%Order{} = order),
    do: tax_address(order.user_id && to_string(order.user_id), %{"delivery_address" => order.delivery_address, "brand_id" => order.brand_id})

  defp saved_address(user_id, attrs) when is_binary(user_id) do
    id = get_in(attrs, ["delivery_address", "address_id"]) || attrs["address_id"]
    (is_binary(id) && id != "" && Addresses.get_user_address(user_id, id)) || Addresses.get_default_address(user_id)
  end

  defp saved_address(_user_id, _attrs), do: nil

  # Grocery orders are priced by distance, so the hold and the order must both know
  # where it goes: the same address resolution `Udo.Orders.create_order/3` does.
  # If it fails (no address, out of zone), the order is priced without it and
  # create_order refuses it anyway. Fixed-price orders skip the lookup.
  # Any `road_miles` the client sent is dropped here: only the server sets it.
  defp put_location(user, attrs) do
    attrs = Map.update(attrs, "delivery_address", %{}, fn
      %{} = delivery -> Map.drop(delivery, ["road_miles", :road_miles])
      _ -> %{}
    end)

    with :grocery <- pricing_kind(attrs["brand_id"]),
         {:ok, location} <- Orders.check_delivery_address(user, attrs) do
      Orders.put_delivery_location(attrs, location)
    else
      _ -> attrs
    end
  end

  defp road_miles_of(attrs) do
    case attrs["delivery_address"] do
      %{"road_miles" => miles} when is_number(miles) -> miles
      _ -> nil
    end
  end

  defp put_road_miles(attrs, nil), do: attrs
  defp put_road_miles(attrs, miles), do: put_in(attrs, ["delivery_address", "road_miles"], miles)

  # The hold's miles, worked out once: the web page passes the number it showed
  # (`opts[:miles]`, server code only, never request params); otherwise one Google call.
  defp hold_miles(attrs, page_miles) do
    if pricing_kind(attrs["brand_id"]) == :grocery and Orders.delivery_point(attrs["delivery_address"]) do
      if is_number(page_miles), do: page_miles * 1.0, else: delivery_miles(attrs["brand_id"], attrs["delivery_address"])
    end
  end

  # Kept on the hold with the spot they were measured to (~10 m), so the order is
  # priced with the same number and refused if the address changed in between.
  defp put_miles_metadata(metadata, attrs) do
    case {road_miles_of(attrs), Orders.delivery_point(attrs["delivery_address"])} do
      {miles, {_, _} = point} when is_number(miles) -> Map.merge(metadata, %{"miles" => Float.to_string(miles), "miles_to" => spot(point)})
      _ -> metadata
    end
  end

  defp spot({lat, lng}), do: "#{Float.round(lat, 4)},#{Float.round(lng, 4)}"

  # The hold is read before pricing (its tax, and grocery miles); `verify/5` reuses it, so
  # it's still one Stripe call.
  defp held_intent(intent_id) do
    case Payments.adapter().retrieve_intent(intent_id) do
      {:ok, intent} -> {:ok, intent}
      {:error, reason} -> {:error, {:payment_unavailable, reason}}
    end
  end

  defp with_held_miles(attrs, intent) do
    meta = intent.metadata || %{}

    case meta["miles_to"] do
      nil ->
        {:ok, attrs}

      to ->
        point = Orders.delivery_point(attrs["delivery_address"])

        case point && spot(point) == to && Float.parse(to_string(meta["miles"])) do
          {miles, _} -> {:ok, put_road_miles(attrs, miles)}
          _ -> {:error, :address_changed}
        end
    end
  end

  # Old app builds (no `serverPricing`) show the fees they sent. Never charge them
  # more than that: they're asked to update instead. Charging less is fine.
  defp shown_fees_ok(attrs, price) do
    shown = Money.add(attrs["delivery_fee"], attrs["service_fee"])

    if attrs["server_pricing"] in [true, "true"] or not Decimal.lt?(shown, Money.add(price.delivery_fee, price.service_fee)),
      do: :ok,
      else: {:error, :update_app}
  end

  defp put_price(attrs, q, user_id) do
    Map.merge(attrs, %{
      # Each line keeps its place in the tax calculation, so picking can find its rate after
      # other lines are removed.
      "items_snapshot" => (attrs["items_snapshot"] || []) |> Enum.with_index() |> Enum.map(fn {line, i} -> Map.put(line, "tax_ref", "item-#{i}") end),
      "subtotal" => q.subtotal,
      "tax" => q.tax,
      "total_amount" => q.total,
      "delivery_fee" => q.delivery_fee,
      "service_fee" => q.service_fee,
      "tip" => Money.new(attrs["tip"]),
      "tax_details" => tax_details(q, attrs, user_id)
    })
  end

  # Saved on the order: the Stripe calculation, each line's tax (every page) for the estimate
  # while picking, the subtotal it was worked out on (the overall rate when the line taxes
  # couldn't be read) and the address, so "picked" is taxed at the same place.
  defp tax_details(q, attrs, user_id) do
    tax = q.tax_result

    %{"source" => "stripe", "calculation_id" => tax.calculation_id, "tax_cents" => tax.tax_cents,
      "subtotal_cents" => Payments.cents(q.subtotal), "address" => address_map(tax[:address] || tax_address(user_id, attrs)),
      "line_taxes" => Payments.line_taxes(tax.calculation_id, tax.shipping_tax_cents)}
  end

  defp address_map(nil), do: nil
  defp address_map(address), do: Map.new(address, fn {k, v} -> {to_string(k), v} end)

  # The hold carries the tax it was made with (a few short values: Stripe allows 500
  # characters per value). The line taxes are read from Stripe when the order is placed.
  defp put_tax_metadata(metadata, tax) do
    Map.merge(metadata, %{"tax_source" => "stripe", "tax_cents" => to_string(tax.tax_cents),
                          "tax_calc" => tax.calculation_id, "tax_ship" => to_string(tax.shipping_tax_cents)})
  end

  @doc false
  # The tax a hold was made with, or `{:error, :hold_without_tax}`: a hold with no Stripe tax
  # on it (missing, malformed, or from before Stripe Tax) never becomes an order. No default.
  # A 409, not a 5xx: the apps retry 5xx on POST /orders, and retrying can't fix this hold.
  def held_tax(%{metadata: %{"tax_source" => "stripe", "tax_calc" => "taxcalc_" <> _ = calc} = meta}) do
    with {tax, ""} when tax >= 0 <- Integer.parse(to_string(meta["tax_cents"])),
         {ship, ""} when ship >= 0 <- Integer.parse(to_string(meta["tax_ship"])) do
      {:ok, %{tax_cents: tax, shipping_tax_cents: ship, calculation_id: calc, expires_at: nil, breakdown: []}}
    else
      _ -> {:error, :hold_without_tax}
    end
  end

  def held_tax(_intent), do: {:error, :hold_without_tax}

  @doc """
  Holds the card for this checkout. Returns what the client needs to confirm it.
  `extra_metadata` is stored on the hold (the web keeps its fees there for the
  bank-redirect return page).

  `opts[:idempotency_key]` (the apps' optional `Idempotency-Key` header) makes a
  retried request return the same hold instead of a second one. Clients derive it
  from the order contents, so a changed cart, tip or address gets a new key.
  """
  def start(user, attrs, extra_metadata \\ %{}, opts \\ []) do
    # Phone step first (it may switch accounts), so a hold is never made for the wrong account.
    with :ok <- verified_phone(user),
         :ok <- open_for_orders(),
         {:ok, attrs} <- from_server_cart(user, Map.delete(attrs, "tax_details")),
         attrs = put_location(user, attrs),
         attrs = put_road_miles(attrs, hold_miles(attrs, opts[:miles])),
         {:ok, %{total: total} = q} <- price(attrs, user_id: user.id, limit: {:hold, user.id}),
         :ok <- shown_tax_ok(attrs, q, user.id),
         :ok <- shown_fees_ok(attrs, q),
         hold = Payments.hold_cents(total),
         metadata =
           extra_metadata
           |> Map.merge(Payments.metadata(user.id, attrs["brand_id"], attrs["cart_id"]))
           |> put_sig(attrs["cart_sig"])
           |> put_miles_metadata(attrs)
           |> put_tax_metadata(q.tax_result),
         # Before the intent: no key the client can use means no hold at all.
         {:ok, publishable_key} <- publishable_key(),
         {:ok, intent} <- create_intent(user, hold, metadata, opts[:idempotency_key]) do
      {:ok,
       %{
         payment_intent_id: intent.id,
         client_secret: intent.client_secret,
         total: Money.to_string(total),
         hold_amount: Payments.cents_to_money(hold),
         hold_cents: hold,
         publishable_key: publishable_key
       }}
    end
  end

  @doc """
  The price `start/4` would hold, with its tax, without holding anything (the web checkout page
  shows it). Same steps as the hold, so the hold reuses this tax calculation (the cache in
  `Udo.Payments.calculate_tax/3`) and the customer is held for exactly the tax they saw.
  `opts[:miles]`: the page's road miles, as for `start/4`.
  """
  def quote(user, attrs, opts \\ []) do
    with :ok <- open_for_orders(),
         {:ok, attrs} <- from_server_cart(user, Map.delete(attrs, "tax_details")) do
      attrs = put_location(user, attrs)
      attrs = put_road_miles(attrs, hold_miles(attrs, opts[:miles]))

      with {:ok, q} <- price(attrs, user_id: user.id, limit: {:quote, user.id}),
           do: {:ok, Map.put(q, :tax_quote, sign_quote(user.id, q, attrs))}
    end
  end

  defp open_for_orders, do: if(Udo.Payments.Tax.paused?(), do: {:error, :paused}, else: :ok)

  # The tax gate: the hold must say which tax the customer saw (`shown_tax_cents`, from the
  # quote). None: an app build that worked tax out on the phone, asked to update (426) once
  # "Strict tax check" is on; until then the hold just uses Stripe's tax. A different number:
  # the customer saw another tax, so they get the new price first (409).
  defp shown_tax_ok(attrs, q, user_id) do
    case parse_cents(attrs["shown_tax_cents"]) do
      nil ->
        if Udo.Payments.Tax.strict_tax_check?() do
          {:error, :update_app}
        else
          Logger.info("[tax] hold without shown tax (old app); using Stripe's")
          :ok
        end

      shown when shown == q.tax_result.tax_cents -> :ok
      _other -> {:error, {:price_changed, Map.put(q, :tax_quote, sign_quote(user_id, q, attrs))}}
    end
  end

  defp parse_cents(n) when is_integer(n) and n >= 0, do: n

  defp parse_cents(n) when is_binary(n) do
    case Integer.parse(n) do
      {cents, ""} when cents >= 0 -> cents
      _ -> nil
    end
  end

  defp parse_cents(_n), do: nil

  defp verified_phone(%{phone: phone}) when is_binary(phone) and phone != "", do: :ok
  defp verified_phone(_), do: {:error, :phone_required}

  # Stripe keys are account-wide: scoping them to the user means one customer's key
  # can never return another customer's intent. Anything that doesn't look like a
  # client-made key is ignored rather than trusted.
  defp create_intent(user, hold, metadata, key) when is_binary(key) do
    if key =~ ~r/^[A-Za-z0-9_-]{8,100}$/ do
      case Payments.adapter().create_intent(hold, metadata, idempotency_key: "intent:#{user.id}:#{key}") do
        # Same key, different params (a client bug, or a retry past Stripe's 24h):
        # never let that block a payment.
        {:error, :idempotency_conflict} ->
          Logger.warning("[payments] idempotency key reused with different params; holding without it")
          Payments.adapter().create_intent(hold, metadata, [])

        result ->
          result
      end
    else
      create_intent(user, hold, metadata, nil)
    end
  end

  defp create_intent(_user, hold, metadata, _key), do: Payments.adapter().create_intent(hold, metadata, [])

  # Blank or the wrong mode for the secret key (see Udo.Payments.Guard): 503, not a broken sheet.
  defp publishable_key do
    case Payments.publishable_key() do
      nil -> {:error, :not_configured}
      key -> {:ok, key}
    end
  end

  @doc """
  Places the order for a held intent. `{:ok, order}` (new, or the one already
  placed with this intent), or `{:error, reason}` with the hold released.
  """
  def place_order(user, attrs, intent_id) when is_binary(intent_id) and intent_id != "" do
    # An order already placed with this intent comes first: a retry after the
    # ordered lines left the cart must return that order, not reprice an empty cart.
    case Payments.order_for_intent(intent_id) do
      %Order{user_id: user_id} = order when user_id == user.id ->
        {:ok, order}

      %Order{} ->
        {:error, :payment_user_mismatch}

      nil ->
        with :ok <- open_for_orders(),
             {:ok, attrs} <- from_server_cart(user, Map.delete(attrs, "tax_details")),
             attrs = put_location(user, attrs),
             {:ok, intent} <- held_intent(intent_id),
             {:ok, attrs} <- with_held_miles(attrs, intent),
             {:ok, tax} <- held_tax(intent),
             {:ok, q} <- price(attrs, user_id: user.id, tax: tax),
             :ok <- shown_fees_ok(attrs, q) do
          create(user, put_price(attrs, q, user.id), intent_id, intent)
        else
          error -> refuse(error, user, intent_id)
        end
    end
  end

  def place_order(_user, _attrs, _intent_id), do: {:error, :payment_required}

  defp create(user, attrs, intent_id, intent) do
    hold = Payments.hold_cents(attrs["total_amount"])

    attrs =
      Map.merge(attrs, %{
        "payment_intent_id" => intent_id,
        "authorized_cents" => hold,
        "payment_status" => "authorized"
      })

    user
    |> Orders.create_order(attrs,
      authorize_payment: fn _user, _attrs -> verify(user, intent_id, hold, attrs["cart_sig"], intent) end,
      clear_cart: cart_to_clear(attrs)
    )
    |> after_create(user, intent_id)
  end

  @doc """
  Orders from a saved cart (web, and app builds that send `cartId`) are priced from
  that cart, never from lines or prices the client sent: the user's own cart, exactly
  the `cart_item_ids` asked for (all lines if none are given), at today's catalog price.
  Adds `cart_sig`, the fingerprint the hold keeps. Without a `cart_id` (older app
  builds, restaurant carts kept on the phone) the attrs are returned as they are.

  Errors: `:cart_not_found`, `:cart_changed` (a line asked for is gone), and
  `{:items_unavailable, [%{cart_item_id, name}]}`.
  """
  def from_server_cart(user, %{"cart_id" => cart_id} = attrs) when cart_id not in [nil, ""] do
    with %Udo.Carts.Cart{} = cart <- Carts.get_user_cart(user.id, cart_id) || {:error, :cart_not_found},
         {:ok, items} <- asked_lines(cart, attrs["cart_item_ids"]),
         {priced, []} <- Carts.check_lines(cart.brand_id, items) do
      Carts.refresh_lines(user.id, cart.brand_id, priced)
      lines = Carts.order_lines(priced)

      {:ok,
       Map.merge(attrs, %{
         "brand_id" => cart.brand_id,
         "cart_id" => cart.id,
         "cart_item_ids" => Enum.map(items, & &1.id),
         "items_snapshot" => lines,
         "item_count" => lines |> Enum.map(& &1["qty"]) |> Enum.sum(),
         "cart_sig" => Carts.cart_sig(priced)
       })}
    else
      {:error, _} = error -> error
      {_priced, unavailable} -> {:error, {:items_unavailable, Enum.map(unavailable, &%{cart_item_id: &1.id, name: &1.name})}}
    end
  end

  def from_server_cart(_user, attrs), do: {:ok, attrs}

  defp asked_lines(%{items: []}, _ids), do: {:error, :cart_changed}
  defp asked_lines(%{items: items}, ids) when ids in [nil, []], do: {:ok, items}

  defp asked_lines(%{items: items}, ids) when is_list(ids) do
    ids = ids |> Enum.map(&to_string/1) |> Enum.uniq()
    asked = Enum.filter(items, &(&1.id in ids))
    if length(asked) == length(ids), do: {:ok, asked}, else: {:error, :cart_changed}
  end

  defp asked_lines(_cart, _ids), do: {:error, :cart_changed}

  defp put_sig(metadata, nil), do: metadata
  defp put_sig(metadata, sig), do: Map.put(metadata, "cart_sig", sig)

  # Saved carts (`from_server_cart/2`): the lines that were priced leave the cart
  # with the order, and nothing else does.
  defp cart_to_clear(%{"cart_id" => cart_id, "cart_item_ids" => [_ | _] = ids}) do
    case Ecto.UUID.cast(cart_id) do
      {:ok, cart_id} -> {cart_id, for(id <- ids, {:ok, id} <- [Ecto.UUID.cast(id)], do: id)}
      :error -> nil
    end
  end

  defp cart_to_clear(_attrs), do: nil

  defp verify(user, intent_id, hold, sig, intent) do
    user_id = to_string(user.id)
    retrieved = if intent, do: {:ok, intent}, else: Payments.adapter().retrieve_intent(intent_id)

    case retrieved do
      {:ok, %{metadata: %{"user_id" => other}}} when other != user_id -> {:error, :payment_user_mismatch}
      # The cart changed between the hold and the order (another tab or device, a
      # price edit). Holds made before fingerprints were kept have none: not checked.
      {:ok, %{metadata: %{"cart_sig" => held}}} when is_binary(sig) and held != sig -> {:error, :cart_changed}
      {:ok, %{status: "requires_capture", amount: ^hold}} -> :ok
      {:ok, %{status: "requires_capture", amount: amount}} -> {:error, {:payment_amount_mismatch, amount, hold}}
      {:ok, %{status: status}} -> {:error, {:payment_not_authorized, status}}
      {:error, reason} -> {:error, {:payment_unavailable, reason}}
    end
  end

  # A new order is saved (the insert's transaction has committed): offer it to online
  # workers. The push goes out in the background (Udo.Push.notify_providers/4), and any
  # error here is only logged: the order is placed either way. Retries and races below
  # return the order already placed and don't offer it again.
  defp after_create({:ok, order}, _user, _intent_id) do
    try do
      Udo.Orders.send_offer(order)
    rescue
      e -> Logger.error("[offers] couldn't offer order #{order.id}: #{Exception.message(e)}")
    end

    {:ok, order}
  end

  defp after_create({:error, %Ecto.Changeset{} = changeset} = error, user, intent_id) do
    # Two requests raced with the same intent: the other one placed it.
    if Keyword.has_key?(changeset.errors, :payment_intent_id) do
      case Repo.get_by(Order, payment_intent_id: intent_id, user_id: user.id) do
        %Order{} = order -> {:ok, order}
        nil -> refuse(error, user, intent_id)
      end
    else
      refuse(error, user, intent_id)
    end
  end

  defp after_create(error, user, intent_id), do: refuse(error, user, intent_id)

  # No order means no hold: release the customer's card now, not in 7 days.
  defp refuse({:error, reason} = error, user, intent_id) do
    unless match?(:payment_user_mismatch, reason) do
      case Payments.release_orphan(intent_id, to_string(user.id)) do
        {:ok, _} -> Logger.info("[payments] released hold #{intent_id}: order refused (#{inspect(reason)})")
        _ -> :ok
      end
    end

    error
  end
end
