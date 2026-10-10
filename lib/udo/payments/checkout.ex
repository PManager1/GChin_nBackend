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
  """

  require Logger

  alias Udo.{Carts, Geocoding, Metadata, Money, Orders, Payments, Repo}
  alias Udo.Orders.Order
  alias Udo.Picking.Totals

  ## Pricing
  #
  # Grocery stores (`Udo.Brands.grocery_pricing?/1`) are priced by the settings an
  # admin edits on /admin/pricing. Everything else (restaurants, other brand types,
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
  Saves the /admin/pricing form. Values are what the admin types: dollars for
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

    %{delivery_fee: money(delivery), service_fee: money(service), tax: Totals.tax(subtotal)}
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

  @doc "Stripe's estimated cut of a card charge of `total_cents` (for the /admin/pricing warning only)."
  def stripe_fee_cents(total_cents, p), do: round(total_cents * p["stripe_bps"] / 10_000) + p["stripe_fixed_cents"]

  defp money(cents), do: cents |> Decimal.new() |> Decimal.div(100) |> Money.round()

  @doc """
  Server price: subtotal from the lines, tax recomputed, fees always from `fees/2`
  (fees the app sent are never charged), tip as sent. Grocery miles are the server's
  `delivery_address["road_miles"]`, set once per checkout by `start/4` and carried to
  the order through the hold (any value the client sent is dropped first).
  """
  def price(attrs) do
    lines = attrs["items_snapshot"] || []
    subtotal = lines |> Enum.map(& &1["line_total"]) |> Money.sum()
    tax = Totals.tax(subtotal)
    kind = pricing_kind(attrs["brand_id"])
    miles = if kind == :grocery, do: road_miles_of(attrs)

    f =
      fees(subtotal,
        item_count: lines |> Enum.map(&(&1["qty"] || 0)) |> Enum.sum(),
        mode: attrs["delivery_mode"],
        kind: kind,
        miles: miles
      )

    total = Money.sum([subtotal, tax, f.delivery_fee, f.service_fee, attrs["tip"]])
    %{subtotal: subtotal, tax: tax, delivery_fee: f.delivery_fee, service_fee: f.service_fee, total: total}
  end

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

  # Grocery orders read the hold before pricing (its miles); `verify/5` reuses it, so
  # it's still one Stripe call. Other orders keep reading it in `verify/5` only.
  defp held_intent(attrs, intent_id) do
    if pricing_kind(attrs["brand_id"]) == :grocery do
      case Payments.adapter().retrieve_intent(intent_id) do
        {:ok, intent} -> {:ok, intent}
        {:error, reason} -> {:error, {:payment_unavailable, reason}}
      end
    else
      {:ok, nil}
    end
  end

  defp with_held_miles(attrs, nil), do: {:ok, attrs}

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

  @doc "Order attrs with the server's money in place of what the client sent."
  def priced(attrs) do
    q = price(attrs)

    Map.merge(attrs, %{
      "subtotal" => q.subtotal,
      "tax" => q.tax,
      "total_amount" => q.total,
      "delivery_fee" => q.delivery_fee,
      "service_fee" => q.service_fee,
      "tip" => Money.new(attrs["tip"])
    })
  end

  @doc """
  Holds the card for this checkout. Returns what the client needs to confirm it.
  `extra_metadata` is stored on the hold (the web keeps its fees there for the
  bank-redirect return page).

  `opts[:idempotency_key]` (the apps' optional `Idempotency-Key` header) makes a
  retried request return the same hold instead of a second one. Clients derive it
  from the order contents, so a changed cart, tip or address gets a new key.
  """
  def start(user, attrs, extra_metadata \\ %{}, opts \\ []) do
    with {:ok, attrs} <- from_server_cart(user, attrs),
         attrs = put_location(user, attrs),
         attrs = put_road_miles(attrs, hold_miles(attrs, opts[:miles])),
         %{total: total} = q = price(attrs),
         :ok <- shown_fees_ok(attrs, q),
         hold = Payments.hold_cents(total),
         metadata =
           extra_metadata
           |> Map.merge(Payments.metadata(user.id, attrs["brand_id"], attrs["cart_id"]))
           |> put_sig(attrs["cart_sig"])
           |> put_miles_metadata(attrs),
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
        with {:ok, attrs} <- from_server_cart(user, attrs),
             attrs = put_location(user, attrs),
             {:ok, intent} <- held_intent(attrs, intent_id),
             {:ok, attrs} <- with_held_miles(attrs, intent),
             :ok <- shown_fees_ok(attrs, price(attrs)) do
          create(user, priced(attrs), intent_id, intent)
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
