defmodule Udo.Orders do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.{Addresses, Geocoding}
  alias Udo.Orders.{Order, Status}
  alias Udo.Carts.CartItem

  def list_user_orders(user_id) do
    Order
    |> where([o], o.user_id == ^user_id)
    |> order_by([o], desc: o.inserted_at)
    |> Repo.all()
  end

  @doc """
  One page of the user's orders, newest first: `{:ok, orders, next_cursor}`, the
  cursor nil on the last page. `limit` defaults to 50 (max 100); `before` is the
  cursor from the previous page.
  """
  def page_user_orders(user_id, opts \\ []) do
    limit = opts |> Keyword.get(:limit, 50) |> clamp_limit()

    with {:ok, after_order} <- decode_cursor(opts[:before]) do
      query =
        from o in Order,
          where: o.user_id == ^user_id,
          order_by: [desc: o.inserted_at, desc: o.id],
          limit: ^(limit + 1)

      query =
        case after_order do
          nil -> query
          {at, id} -> where(query, [o], o.inserted_at < ^at or (o.inserted_at == ^at and o.id < ^id))
        end

      {page, rest} = query |> Repo.all() |> Enum.split(limit)
      {:ok, page, if(rest != [], do: encode_cursor(List.last(page)))}
    end
  end

  defp clamp_limit(n) when is_integer(n), do: n |> max(1) |> min(100)

  defp clamp_limit(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} -> clamp_limit(i)
      _ -> 50
    end
  end

  defp clamp_limit(_n), do: 50

  defp encode_cursor(%Order{inserted_at: at, id: id}),
    do: Base.url_encode64("#{NaiveDateTime.to_iso8601(at)}|#{id}", padding: false)

  defp decode_cursor(nil), do: {:ok, nil}
  defp decode_cursor(""), do: {:ok, nil}

  defp decode_cursor(cursor) when is_binary(cursor) do
    with {:ok, raw} <- Base.url_decode64(cursor, padding: false),
         [at, id] <- String.split(raw, "|", parts: 2),
         {:ok, at} <- NaiveDateTime.from_iso8601(at),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {at, id}}
    else
      _ -> {:error, :bad_cursor}
    end
  end

  defp decode_cursor(_cursor), do: {:error, :bad_cursor}

  # nil (404) for ids that aren't UUIDs, e.g. GET /orders/competitor-estimate from the app
  def get_user_order(user_id, order_id) do
    case Ecto.UUID.cast(order_id) do
      {:ok, id} ->
        Order
        |> where([o], o.user_id == ^user_id and o.id == ^id)
        |> Repo.one()

      :error ->
        nil
    end
  end

  @doc """
  Places an order. Steps run in this order, and it must stay this way:

    1. Service-area check on the delivery address (fails closed)
    2. Payment authorization (`opts[:authorize_payment]`, a no-op until payments land)
    3. Insert

  The address comes from the user's saved row (`attrs["address_id"]`, else their
  default address), never from coordinates in the request.

  `opts[:clear_cart]` (`{cart_id, cart_item_ids}`, web checkout) removes the
  ordered lines from the user's cart in the same transaction as the insert: a
  refused or failed order leaves the cart as it was. Only those lines go, so an
  item added from another tab mid-checkout stays (an ordered line whose quantity
  changed meanwhile goes whole).
  """
  @spec create_order(map(), map(), keyword()) ::
          {:ok, Order.t()} | {:error, Ecto.Changeset.t() | Addresses.zone_error() | term()}
  def create_order(user, attrs, opts \\ []) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
    authorize_payment = Keyword.get(opts, :authorize_payment, fn _user, _attrs -> :ok end)

    with {:ok, location} <- check_delivery_address(user, attrs),
         attrs = put_delivery_location(attrs, location),
         # Payment authorization goes here: after the zone check, never before it.
         :ok <- authorize_payment.(user, attrs) do
      changeset = Order.changeset(%Order{}, Map.put(attrs, "user_id", user.id))

      case Keyword.get(opts, :clear_cart) do
        nil -> Repo.insert(changeset)
        {cart_id, item_ids} -> insert_and_clear_cart(user, changeset, cart_id, item_ids)
      end
    end
  end

  defp insert_and_clear_cart(user, changeset, cart_id, item_ids) do
    ordered_items =
      from i in CartItem,
        join: c in assoc(i, :cart),
        where: i.cart_id == ^cart_id and i.id in ^item_ids and c.user_id == ^user.id

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:order, changeset)
    |> Ecto.Multi.delete_all(:cart_items, ordered_items)
    |> Repo.transaction()
    |> case do
      {:ok, %{order: order}} ->
        Udo.Carts.notify(user.id, order.brand_id)
        {:ok, order}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  @doc """
  Checks where an order would be delivered without placing it, so clients can
  validate before showing payment. Same resolution and errors as `create_order/3`.
  """
  @spec check_delivery_address(map(), map()) ::
          {:ok, %{address_id: String.t() | nil, lat: float(), lng: float()}}
          | {:error, Addresses.zone_error()}
  def check_delivery_address(user, attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    case saved_address(user.id, attrs["address_id"]) do
      %Udo.Address{} = address ->
        with {:ok, address} <- Addresses.check_saved_address(address) do
          {:ok, %{address_id: address.id, lat: address.latitude, lng: address.longitude}}
        end

      nil ->
        # Old app builds with no saved address: geocode the full address they sent.
        with {:ok, place} <- Geocoding.geocode_text(full_address(attrs["delivery_address"])),
             :ok <- Addresses.check_zone(place) do
          {:ok, %{address_id: nil, lat: place.lat, lng: place.lng}}
        end
    end
  end

  defp saved_address(user_id, address_id) when is_binary(address_id) and address_id != "" do
    Addresses.get_user_address(user_id, address_id) || Addresses.get_default_address(user_id)
  end

  defp saved_address(user_id, _address_id), do: Addresses.get_default_address(user_id)

  # Every part the client sent, never the street alone: a bare "123 Main St" could
  # geocode to any city. A street line with commas is already a full address.
  defp full_address(%{} = delivery) do
    street = delivery["street"] |> to_string() |> String.trim()

    rest =
      ~w(cityStateZip city state zip zipCode)
      |> Enum.map(&(delivery[&1] |> to_string() |> String.trim()))
      |> Enum.reject(&(&1 == ""))

    cond do
      rest != [] -> Enum.join([street | rest], ", ")
      String.contains?(street, ",") -> street
      true -> nil
    end
  end

  defp full_address(_delivery), do: nil

  @doc """
  Puts server-resolved coordinates (`check_delivery_address/2`) on the order's
  delivery address; anything the client sent is replaced. Also used by
  `Udo.Payments.Checkout` so the hold is priced for the same spot.
  """
  def put_delivery_location(attrs, location) do
    delivery =
      case attrs["delivery_address"] do
        %{} = map -> Map.new(map, fn {k, v} -> {to_string(k), v} end)
        _ -> %{}
      end
      |> Map.drop(["lat", "lng"])
      |> Map.merge(%{
        "latitude" => location.lat,
        "longitude" => location.lng,
        "address_id" => location.address_id
      })

    Map.put(attrs, "delivery_address", delivery)
  end

  # Status, items and money change only through Udo.Picking after an order is placed.

  ## Offers: a placed order, sent to every online worker (U-DO Pro popup)
  #
  # The order is the offer: offer_id is the order id and accepting is the normal
  # claim (Udo.Picking.claim/2). Sent live on the "offers" PubSub topic, which
  # UdoWeb.OrderChannel forwards to workers joined to "offers:lobby", and as a push to
  # online workers. Unclaimed orders are offered again every 2 minutes (the sweeper).

  @pubsub Udo.PubSub
  @offers_topic "offers"
  @resend_after_s 120

  def subscribe_offers, do: Phoenix.PubSub.subscribe(@pubsub, @offers_topic)

  @doc """
  The order as workers see it before claiming. `type` picks the popup ("grocery",
  "restaurant"; apps skip types they don't know). Never the street address: only the
  delivery city, until the shopper has finished picking (as in `UdoWeb.Api.PickingJSON`).

  Map pins: `pickup` is the store (`pickup_location/1`), `dropoff` the customer. For a
  real order `dropoff` is a rough spot (rounded to ~0.5 mi) and `distance` is rounded to
  the half mile, so the two together can't pinpoint the house. Mock orders are exact.
  No customer lat/lng: `distance` and `dropoff` are nil.
  """
  def offer(%Order{} = order) do
    type = offer_type(order.brand_id)
    mock = mock_order?(order)
    store = pickup_location(order)
    customer = delivery_point(order.delivery_address)
    miles = shown_miles(trip_miles(order, store, customer), mock)
    pay = offer_pay(order)

    %{
      offer_id: order.id,
      order_number: order.order_number,
      type: type,
      distance: miles,
      place_name: order.brand_name,
      neighborhood: neighborhood(order.delivery_address),
      pay_total: pay.total,
      base_pay: pay.base,
      tip: pay.tip,
      details: offer_details(type, order, miles),
      pickup: store && %{lat: store.latitude, lng: store.longitude},
      dropoff: dropoff_point(customer, mock),
      # FIX: mock orders (testers only); the apps show a TEST ORDER badge.
      mock: mock
    }
  end

  defp offer_type(brand_id) do
    case Repo.get(Udo.Brands.Brand, brand_id) do
      %{brand_type: brand_type} -> if Udo.Brands.food_store?(brand_type), do: "restaurant", else: "grocery"
      nil -> "grocery"
    end
  end

  defp offer_details("restaurant", order, miles),
    do: %{restaurant_name: order.brand_name, pickup_to_dropoff_mi: miles}

  defp offer_details("grocery", order, _miles) do
    items = Enum.map(order.items_snapshot || [], &Udo.Picking.Items.normalize/1)
    missing = for item <- items, item["image_url"] in [nil, ""], do: item["product_id"]
    catalog = if missing == [], do: %{}, else: Udo.Products.picking_info(order.brand_id, missing)

    %{
      store_name: order.brand_name,
      item_count: length(items),
      unit_count: items |> Enum.map(& &1["qty"]) |> Enum.sum(),
      items:
        Enum.map(items, fn item ->
          image = blank_to_nil(item["image_url"]) || get_in(catalog, [item["product_id"], :image_url])
          %{name: item["name"], image_url: image, qty: item["qty"]}
        end)
    }
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # Grocery: the /admin/pricing driver settings; other stores $7.00 + $0.50 per unit
  # (`Udo.Payments.Checkout.driver_pay/4`). The road miles saved on the order, so the
  # pay is the same on every repeat. The tip is the customer's real tip.
  @doc false
  def offer_pay(%Order{} = order) do
    alias Udo.Payments.Checkout

    units = (order.items_snapshot || []) |> Enum.map(&Udo.Picking.Items.normalize(&1)["qty"]) |> Enum.sum()
    miles = trip_miles(order, pickup_location(order), delivery_point(order.delivery_address))
    base = Checkout.driver_pay(Checkout.pricing_kind(order.brand_id), units, miles) |> Udo.Payments.cents_to_money() |> Udo.Money.new()
    tip = Udo.Money.new(order.tip || 0)

    %{base: Udo.Money.to_string(base), tip: Udo.Money.to_string(tip), total: Udo.Money.to_string(Udo.Money.add(base, tip))}
  end

  # FIX: uses the branch nearest the customer because the order
  # doesn't save which branch it comes from. Next ticket: save the
  # branch on the order (needs a new column, Jay must approve), then
  # use it here. Pricing by store should use exact miles, not the
  # rounded offer distance.
  @doc """
  Where the shopper picks up: the brand's active, located branch nearest the delivery
  spot (the first one when the customer has no lat/lng), or nil. A `BrandLocation`.
  Used by the offer's map pin and by `UdoWeb.Api.PickingJSON` ("drive to the shop").
  """
  def pickup_location(%Order{brand_id: brand_id, delivery_address: delivery}) do
    locations =
      from(l in Udo.Brands.BrandLocation,
        where: l.brand_id == ^brand_id and l.is_active == true and not is_nil(l.latitude) and not is_nil(l.longitude)
      )
      |> Repo.all()

    case delivery_point(delivery) do
      {lat, lng} -> Enum.min_by(locations, &Udo.Geofencing.haversine_miles(&1.latitude, &1.longitude, lat, lng), fn -> nil end)
      nil -> List.first(locations)
    end
  end

  @doc "The delivery address's `{lat, lng}`, or nil."
  def delivery_point(%{"latitude" => lat, "longitude" => lng}) when is_number(lat) and is_number(lng),
    do: {lat * 1.0, lng * 1.0}

  def delivery_point(_delivery), do: nil

  @doc """
  Straight-line store → customer miles (a `BrandLocation` and a `delivery_point/1`),
  unrounded, or nil. Real driving is often 20–40% longer.
  FIX: add worker → store leg once we use the worker's location.
  """
  def exact_miles(%{latitude: store_lat, longitude: store_lng}, {lat, lng}),
    do: Udo.Geofencing.haversine_miles(store_lat, store_lng, lat, lng) * 1.0

  def exact_miles(_store, _customer), do: nil

  # The road miles worked out at checkout (`Udo.Payments.Checkout`, saved in
  # `delivery_address["road_miles"]`). Orders from before that, and mock orders,
  # use the straight line.
  defp trip_miles(%Order{delivery_address: %{"road_miles" => miles}}, _store, _customer) when is_number(miles), do: miles * 1.0
  defp trip_miles(_order, store, customer), do: exact_miles(store, customer)

  # What the worker sees: mock 0.1 mi; real orders the nearest half mile, never "0 mi".
  defp shown_miles(nil, _mock), do: nil
  defp shown_miles(miles, true), do: Float.round(miles, 1)
  defp shown_miles(miles, false), do: max(round(miles * 2) / 2, 0.5)

  # The customer pin: exact for mock orders (a fake place), a ~0.5 mi grid point otherwise.
  defp dropoff_point(nil, _mock), do: nil
  defp dropoff_point({lat, lng}, true), do: %{lat: lat, lng: lng}
  defp dropoff_point({lat, lng}, false), do: %{lat: Float.round(lat, 2), lng: Float.round(lng, 2)}

  defp neighborhood(%{"city" => city}) when is_binary(city) and city != "", do: city
  defp neighborhood(_delivery), do: nil

  @doc """
  Sends the order to online workers: live to the lobby, plus a push unless `push: false`.
  Marks `last_offered_at`, so the sweeper knows when to send it again.
  """
  def send_offer(%Order{} = order, opts \\ []) do
    now = (opts[:now] || DateTime.utc_now()) |> DateTime.truncate(:second)
    Order |> where([o], o.id == ^order.id) |> Repo.update_all(set: [last_offered_at: now])

    offer = offer(order)
    Phoenix.PubSub.broadcast(@pubsub, @offers_topic, {:offer, offer})
    # FIX: mock orders never push: only testers may see them, live in the lobby.
    if Keyword.get(opts, :push, true) and not offer.mock, do: push_offer(offer)
    :ok
  end

  # FIX: send only to workers near the store (distance filter), not every online worker.
  defp push_offer(offer) do
    title = "New offer · $#{offer.pay_total}"
    body = Enum.join(Enum.reject([offer.place_name, offer.distance && "#{offer.distance} mi"], &is_nil/1), " · ")
    # Small on purpose (a push holds ~4 KB): the app loads the full offer on tap.
    data = %{"type" => "offer", "offer_id" => offer.offer_id, "pay_total" => offer.pay_total}
    Udo.Push.notify_providers(title, body, data, online_only: true)
  end

  @doc "Tells every lobby the offer is gone (claimed or cancelled): their popups close."
  def offer_taken(order_id, reason) do
    Phoenix.PubSub.broadcast(@pubsub, @offers_topic, {:offer_taken, %{offer_id: order_id, reason: reason}})
  end

  @doc """
  Sends again every offer nobody has claimed for 2 minutes. Orders never offered
  (`last_offered_at` nil, placed before offers existed) are left alone.
  """
  def resend_offers(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@resend_after_s, :second)

    open_offers_query()
    |> where([o], o.last_offered_at <= ^cutoff)
    |> limit(50)
    |> Repo.all()
    # FIX: before launch, push only on the first send; resends go on the live channel only (push: false).
    |> Enum.count(&(send_offer(&1, now: now, push: true) == :ok))
  end

  @doc "Offers still open (newest first): shown to a worker who just came online."
  def open_offers do
    open_offers_query() |> order_by([o], desc: o.inserted_at) |> limit(20) |> Repo.all() |> Enum.map(&offer/1)
  end

  @doc "One offer by id: `{:ok, offer}`, `{:error, :offer_taken}` or `{:error, :not_found}`."
  def get_offer(order_id) do
    with {:ok, id} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, id) do
      if is_nil(order.shopper_id) and Status.claimable?(order.status) and Udo.Payments.payment_ok?(order),
        do: {:ok, offer(order)},
        else: {:error, :offer_taken}
    else
      _ -> {:error, :not_found}
    end
  end

  # Unclaimed, claimable, card held (same rule as the worker "available" list), already offered once.
  defp open_offers_query do
    from o in Order,
      where: is_nil(o.shopper_id) and o.status in ^Status.claimable_statuses(),
      where: is_nil(o.payment_intent_id) or o.payment_status == "authorized",
      where: not is_nil(o.last_offered_at)
  end

  ## FIX: temporary mock orders for testing offers (testers only). Remove before launch.
  #
  # A mock order is a real orders row with no card hold, marked "[MOCK ORDER]" in the
  # notes and placed by a tester (Udo.Admin.AdminUsers.tester?/1). All three must hold:
  # customers type the notes, and orders from before Stripe have no card hold either.

  @mock_note "[MOCK ORDER]"
  @mock_cooldown_s 5

  @doc "A mock order: the marker, no card hold, and a tester as the customer."
  def mock_order?(%Order{delivery_notes: @mock_note, payment_intent_id: nil, user_id: user_id}),
    do: Udo.Admin.AdminUsers.tester?(%{id: user_id})

  def mock_order?(_order), do: false

  # The same three checks as `mock_order?/1`, in SQL.
  defp mock_orders_query do
    from o in Order,
      where: o.delivery_notes == @mock_note and is_nil(o.payment_intent_id),
      where: o.user_id in subquery(Udo.Admin.AdminUsers.testers_query())
  end

  @doc """
  A mock order from a random real store, offered like a real one (to testers only).
  `type` is "grocery" (real catalog products with images) or "restaurant" (made-up menu
  lines). The tester is the customer; the delivery spot is a fake place ~1.5 mi from the
  store. `{:ok, order}`, or `{:error, :too_soon | :no_store}`.
  """
  def create_mock_order(user, type) when type in ~w(grocery restaurant) do
    with :ok <- mock_cooldown(user.id),
         {brand, location} <- mock_store(type) || {:error, :no_store},
         [_ | _] = lines <- mock_lines(type, brand) do
      subtotal = lines |> Enum.map(& &1["line_total"]) |> Udo.Money.sum()
      tax = Udo.Money.mult(subtotal, "0.06")
      fees = %{delivery_fee: "5.00", service_fee: "1.50", tip: "2.00"}
      total = Udo.Money.sum([subtotal, tax, fees.delivery_fee, fees.service_fee, fees.tip])

      attrs =
        Map.merge(fees, %{
          user_id: user.id,
          brand_id: brand.id,
          brand_name: brand.name,
          brand_logo_url: brand.logo_url,
          status: "confirmed",
          subtotal: subtotal,
          tax: tax,
          total_amount: total,
          item_count: lines |> Enum.map(& &1["qty"]) |> Enum.sum(),
          items_snapshot: lines,
          delivery_notes: @mock_note,
          delivery_address: %{
            "street" => "[MOCK] 100 Test St",
            "city" => location.city,
            "latitude" => location.latitude + 0.015,
            "longitude" => location.longitude + 0.015
          }
        })

      with {:ok, order} <- %Order{} |> Order.changeset(attrs) |> Repo.insert() do
        send_offer(order)
        {:ok, order}
      end
    else
      [] -> {:error, :no_store}
      error -> error
    end
  end

  def create_mock_order(_user, _type), do: {:error, :invalid_type}

  defp mock_cooldown(user_id) do
    since = NaiveDateTime.add(NaiveDateTime.utc_now(), -@mock_cooldown_s, :second)

    recent? =
      Repo.exists?(
        from o in Order,
          where: o.user_id == ^user_id and o.delivery_notes == @mock_note and o.inserted_at > ^since
      )

    if recent?, do: {:error, :too_soon}, else: :ok
  end

  # A random active store of this type with a located branch (grocery: with pictured products).
  defp mock_store(type) do
    food = Udo.Brands.food_types()

    query =
      from b in Udo.Brands.Brand,
        as: :brand,
        join: l in Udo.Brands.BrandLocation,
        on: l.brand_id == b.id and l.is_active == true and not is_nil(l.latitude) and not is_nil(l.longitude),
        where: b.is_active == true,
        order_by: fragment("random()"),
        limit: 1,
        select: {b, l}

    query =
      case type do
        "restaurant" ->
          where(query, [b], b.brand_type in ^food)

        "grocery" ->
          where(query, [b], b.brand_type not in ^food)
          |> where([b], exists(pictured_products_query() |> where([bp], bp.brand_id == parent_as(:brand).id)))
      end

    Repo.one(query)
  end

  defp pictured_products_query do
    from bp in Udo.Brands.BrandProduct,
      join: p in Udo.Products.Product,
      on: p.id == bp.product_id,
      where: bp.is_available == true and not is_nil(p.image_url) and p.image_url != ""
  end

  defp mock_lines("grocery", brand) do
    pictured_products_query()
    |> where([bp], bp.brand_id == ^brand.id)
    |> order_by(fragment("random()"))
    |> limit(6)
    |> select([bp, p], %{product_id: p.id, name: p.name, price: bp.price, image_url: p.image_url})
    |> Repo.all()
    |> Enum.map(fn product ->
      Udo.Picking.Items.new_line(%{
        "product_id" => product.product_id,
        "name" => product.name,
        "price" => product.price || "1.00",
        "qty" => Enum.random(1..2),
        "image_url" => product.image_url
      })
    end)
  end

  defp mock_lines("restaurant", _brand) do
    [
      Udo.Picking.Items.new_line(%{"name" => "Chicken burrito bowl", "price" => "11.50", "qty" => 1}),
      Udo.Picking.Items.new_line(%{"name" => "Chips & guacamole", "price" => "4.25", "qty" => 2})
    ]
  end

  @doc """
  Deletes every mock order (claimed or not) and its messages; tracking points go with
  the order. Open popups close. Returns `{:ok, count}`.
  """
  def delete_mock_orders do
    ids = mock_orders_query() |> select([o], o.id) |> Repo.all()

    Ecto.Multi.new()
    |> Ecto.Multi.delete_all(:messages, from(m in Udo.Messages.Message, where: m.order_id in ^ids))
    |> Ecto.Multi.delete_all(:orders, from(o in Order, where: o.id in ^ids))
    |> Repo.transaction()
    |> case do
      {:ok, _} ->
        Enum.each(ids, &offer_taken(&1, "cancelled"))
        {:ok, length(ids)}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  ## Worker "Online" switch: online workers get offer pushes.
  # FIX: a worker who quits the app without going offline stays online (logout does turn it off).

  def online?(user_id) do
    Repo.one(from p in Udo.Admin.AdminProfile, where: p.id == ^user_id, select: p.is_online) == true
  end

  def set_online(user_id, online?) when is_boolean(online?) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    from(p in Udo.Admin.AdminProfile, where: p.id == ^user_id)
    |> Repo.update_all(set: [is_online: online?, online_at: if(online?, do: now)])

    :ok
  end
end
