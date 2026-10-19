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
  @doc false
  # The one-line address an old app build sent (Udo.Payments.Checkout taxes by it too).
  def full_address(%{} = delivery) do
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

  def full_address(_delivery), do: nil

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

  ## Offers: a placed order, sent to every online worker (Pro app popup)
  #
  # The order is the offer: offer_id is the order id and accepting is the normal
  # claim (Udo.Picking.claim/2). Sent live on the "offers" PubSub topic, which
  # UdoWeb.OrderChannel forwards to workers joined to "offers:lobby", and as a push to
  # online workers. Unclaimed orders are offered again every 2 minutes (the sweeper).

  @pubsub Udo.PubSub
  @offers_topic "offers"
  @resend_after_s 120

  def subscribe_offers, do: Phoenix.PubSub.subscribe(@pubsub, @offers_topic)

  @doc "Tells the worker's open lobby channel that a selfie is needed (Udo.Orders.Selfie): no more offers."
  def broadcast_selfie_required(user_id),
    do: Phoenix.PubSub.broadcast(@pubsub, @offers_topic, {:selfie_required, user_id})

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
          # sold_by_weight + unit: the apps show "2 lb" instead of "×2" on the photo.
          %{
            name: item["name"],
            image_url: image,
            qty: item["qty"],
            sold_by_weight: item["sold_by_weight"] == true,
            unit: item["unit"]
          }
        end)
    }
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # Grocery: the /a/pricing driver settings; other stores $7.00 + $0.50 per unit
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
  # `delivery_address["road_miles"]`; mock orders save it too). Orders from before
  # that use the straight line.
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
    Udo.Push.notify_providers(title, body, data, online_only: true, free_only: true, declined_order: offer.offer_id)
  end

  ## Busy workers: one order at a time. A worker with an active order gets no offers
  # (lobby or push) and can't claim another (`Udo.Picking.claim/2`).

  @busy_statuses ~w(picking picked in_transit)

  def busy_statuses, do: @busy_statuses

  @doc "True when the worker has an order between Accept and delivered."
  def busy?(worker_id) do
    Repo.exists?(from o in Order, where: o.shopper_id == ^worker_id and o.status in @busy_statuses)
  end

  ## Declines: a worker tapped ✕ on an offer (table `offer_declines`, one row per order + worker).
  # For 15 minutes that worker gets no lobby offer and no push for the order (the 2-minute
  # resend too). Going offline or an admin re-send deletes the rows; the sweeper drops rows
  # older than a day. The 60-second popup timer running out is not a decline.

  @decline_ttl_s 15 * 60
  @decline_keep_s 24 * 60 * 60

  @doc "Saves the worker's ✕ on an offer. Quiet for an unknown order (the app hides it either way)."
  def decline_offer(order_id, worker) do
    with {:ok, id} <- Ecto.UUID.cast(order_id),
         true <- Repo.exists?(from o in Order, where: o.id == ^id) do
      # A plain UTC time: the column is `timestamp` (utc_datetime).
      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
      row = %{id: Ecto.UUID.bingenerate(), order_id: Ecto.UUID.dump!(id), worker_id: Ecto.UUID.dump!(worker.id), declined_at: now}
      Repo.insert_all("offer_declines", [row], on_conflict: [set: [declined_at: now]], conflict_target: [:order_id, :worker_id])
    end

    :ok
  end

  @doc "Declines newer than this still count."
  def decline_cutoff(now \\ DateTime.utc_now()), do: DateTime.add(now, -@decline_ttl_s, :second)

  @doc "True when the worker declined this order in the last 15 minutes."
  def declined?(order_id, worker_id) do
    Repo.exists?(declines_query(worker_id) |> where([d], d.order_id == type(^order_id, :binary_id)))
  end

  defp declined_order_ids(worker_id) do
    declines_query(worker_id) |> select([d], type(d.order_id, :binary_id)) |> Repo.all() |> MapSet.new()
  end

  defp declines_query(worker_id) do
    cutoff = decline_cutoff()

    from d in "offer_declines",
      where: d.worker_id == type(^worker_id, :binary_id) and d.declined_at > type(^cutoff, :utc_datetime)
  end

  @doc "Going offline: the worker's declines are gone (a new shift shows everything again)."
  def clear_declines(worker_id) do
    from(d in "offer_declines", where: d.worker_id == type(^worker_id, :binary_id)) |> Repo.delete_all()
    :ok
  end

  defp clear_order_declines(order_ids) do
    from(d in "offer_declines", where: d.order_id in type(^order_ids, {:array, :binary_id})) |> Repo.delete_all()
  end

  @doc "Sweeper: drops declines older than a day, so the table stays small. Returns how many."
  def prune_declines(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@decline_keep_s, :second)
    {count, _} = from(d in "offer_declines", where: d.declined_at < type(^cutoff, :utc_datetime)) |> Repo.delete_all()
    count
  end

  ## Admin re-send (/a/orders): offers out again, declines on them dropped.

  @doc """
  Every open real order (no mocks) goes out again live, with declines on them dropped.
  One push per free online worker ("8 orders are waiting"), not one per order, so a phone
  buzzes once; with a single order it's that order's normal push. Busy workers are skipped
  by the usual rule. Returns `{:ok, count}`.
  """
  def resend_all_open do
    orders = open_real_orders()
    clear_order_declines(Enum.map(orders, & &1.id))
    Enum.each(orders, &send_offer(&1, push: false))

    case orders do
      [] -> :ok
      [order] -> push_offer(offer(order))
      many -> Udo.Push.notify_providers("#{length(many)} orders are waiting", "Open #{Udo.SiteVariables.company_name()} Pro to see them.", %{"type" => "offers_waiting"}, online_only: true, free_only: true)
    end

    {:ok, length(orders)}
  end

  @doc "One open order out again (its declines dropped), with its normal push."
  def resend_open(order_id) do
    with {:ok, order} <- open_offer(order_id) do
      clear_order_declines([order.id])
      send_offer(order)
    end
  end

  @doc "For the admin confirm box: open real orders, and online workers who aren't busy."
  def open_offer_counts do
    drivers =
      from(p in Udo.Admin.AdminProfile,
        where: p.is_online == true,
        where:
          p.is_provider == true or
            fragment("EXISTS (SELECT 1 FROM unnest(?) AS r WHERE lower(r) = 'provider')", p.roles),
        where: p.id not in subquery(from o in Order, where: not is_nil(o.shopper_id) and o.status in @busy_statuses, select: o.shopper_id)
      )
      |> Repo.aggregate(:count)

    %{orders: length(open_real_orders()), drivers: drivers}
  end

  @stuck_after_s 10 * 60

  @doc """
  The admin's red "No driver" tag: minutes an open real order has waited for a driver,
  once that's 10 or more; else nil. Mock orders never (they stay open forever).
  """
  def no_driver_minutes(%Order{} = order, now \\ DateTime.utc_now()) do
    age = if order.inserted_at, do: seconds_since(order.inserted_at, now), else: 0

    if age >= @stuck_after_s and open_order?(order) and not mock_order?(order),
      do: div(age, 60)
  end

  @doc "Nobody has it yet and it can still be claimed (card held): the same rule as an open offer."
  def open_order?(%Order{} = order),
    do: is_nil(order.shopper_id) and Status.claimable?(order.status) and Udo.Payments.payment_ok?(order)

  defp seconds_since(%NaiveDateTime{} = at, now), do: NaiveDateTime.diff(DateTime.to_naive(now), at)
  defp seconds_since(%DateTime{} = at, now), do: DateTime.diff(now, at)

  defp open_real_orders do
    open_offers_query()
    |> where([o], o.id not in subquery(select(mock_orders_query(), [m], m.id)))
    |> order_by([o], asc: o.inserted_at)
    |> limit(50)
    |> Repo.all()
  end

  @doc "Tells every lobby the offer is gone (claimed or cancelled): their popups close."
  def offer_taken(order_id, reason) do
    forget_offer_routes(order_id)
    Phoenix.PubSub.broadcast(@pubsub, @offers_topic, {:offer_taken, %{offer_id: order_id, reason: reason}})
  end

  @doc """
  Sends again every offer nobody has claimed for 2 minutes. Orders never offered
  (`last_offered_at` nil, placed before offers existed) are left alone, and so are
  mock orders: offered once only, so they can't keep the popup busy over real ones.
  """
  def resend_offers(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@resend_after_s, :second)

    open_offers_query()
    |> where([o], o.last_offered_at <= ^cutoff)
    |> where([o], o.id not in subquery(select(mock_orders_query(), [m], m.id)))
    |> limit(50)
    |> Repo.all()
    # FIX: before launch, push only on the first send; resends go on the live channel only (push: false).
    |> Enum.count(&(send_offer(&1, now: now, push: true) == :ok))
  end

  @doc "Offers still open (newest first): shown to a worker who just came online."
  def open_offers do
    open_offers_query() |> order_by([o], desc: o.inserted_at) |> limit(20) |> Repo.all() |> Enum.map(&offer/1)
  end

  @doc "`open_offers/0` without the ones this worker declined in the last 15 minutes."
  def open_offers_for(worker_id) do
    declined = declined_order_ids(worker_id)
    Enum.reject(open_offers(), &MapSet.member?(declined, &1.offer_id))
  end

  @doc "One offer by id: `{:ok, offer}`, `{:error, :offer_taken}` or `{:error, :not_found}`."
  def get_offer(order_id) do
    with {:ok, order} <- open_offer(order_id), do: {:ok, offer(order)}
  end

  defp open_offer(order_id) do
    with {:ok, order} <- fetch_order(order_id) do
      if open_order?(order), do: {:ok, order}, else: {:error, :offer_taken}
    end
  end

  defp fetch_order(order_id) do
    with {:ok, id} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, id) do
      {:ok, order}
    else
      _ -> {:error, :not_found}
    end
  end

  ## Offer route lines: the popup's map draws driver → store and store → customer by road.
  #
  # Google route lookups cost money, so: the store → customer line is the same for every
  # worker and is looked up once per offer, kept in memory (`:offer_routes`, made in
  # `Udo.Application`); each worker may ask 3 times per offer; entries older than an
  # hour are dropped on each write, and an offer's entries when it's taken. Lost on deploy.
  # With 2+ server copies each has its own table (fine at our size).

  @route_table :offer_routes
  @route_calls_per_worker 3
  @pickup_route_calls 10
  @route_ttl_s 3600
  @route_timeout_ms 4_000

  @doc "Makes the in-memory table for offer route lines (called once, in `Udo.Application`)."
  def init_offer_routes do
    if :ets.whereis(@route_table) == :undefined,
      do: :ets.new(@route_table, [:named_table, :public, :set, read_concurrency: true, write_concurrency: true])

    :ok
  end

  @doc """
  Road lines (Google encoded polylines) for an open offer's map, plus the driver → store
  road miles for the card. `worker_point` is the worker's `{lat, lng}` from their phone,
  or nil (then no driver → store line or miles). The
  store → customer line ends at the offer's `dropoff` (a rough spot for real orders), never
  the house. A line Google can't give (error, timeout) is nil: the app draws none.
  Only online workers; mock orders only for testers. Never logs the points.

  The worker who took the order, while it's active, gets their own lines:

    * picking (on the way to the store, PickupScreen): driver → store
    * picked or in transit (DeliverFor): driver → customer, to the real delivery spot
      (the address is theirs to see from picked on); mock orders get it right away

  Each leg has its own budget of 10 Google lookups per order per hour, counted only when
  Google is really asked, so retries on the way to the store can't use up the delivery line.

  `{:ok, %{driver_to_store:, driver_to_store_mi:, store_to_customer:, driver_to_customer:, driver_to_customer_mi:}}` or
  `{:error, :not_found | :offer_taken | :not_online | :rate_limited}`.
  """
  def offer_route(order_id, worker, worker_point) do
    with {:ok, order} <- fetch_order(order_id) do
      cond do
        order.shopper_id == worker.id and order.status in @busy_statuses -> pickup_route(order, worker, worker_point)
        open_order?(order) -> open_offer_route(order, worker, worker_point)
        true -> {:error, :offer_taken}
      end
    end
  end

  @no_route %{
    driver_to_store: nil,
    driver_to_store_mi: nil,
    store_to_customer: nil,
    driver_to_customer: nil,
    driver_to_customer_mi: nil
  }

  defp pickup_route(_order, _worker, nil), do: {:ok, @no_route}

  defp pickup_route(order, worker, worker_point) do
    store = pickup_location(order)

    # {leg, its own rate-limit key, where it ends}; a leg with no end spot is skipped.
    legs =
      [
        Status.pickable?(order.status) &&
          {:driver_to_store, {:pickup, order.id}, store && {store.latitude, store.longitude}},
        (Status.out_for_delivery?(order.status) or mock_order?(order)) &&
          {:driver_to_customer, {:delivery, order.id}, delivery_point(order.delivery_address)}
      ]
      |> Enum.filter(&match?({_leg, _key, {_lat, _lng}}, &1))

    with :ok <- count_legs(legs, worker.id) do
      routes = road_routes(Enum.map(legs, fn {leg, _key, to} -> {leg, worker_point, to} end))

      {:ok,
       Enum.reduce(routes, @no_route, fn
         {_leg, nil}, acc -> acc
         {:driver_to_store, r}, acc -> %{acc | driver_to_store: r.line, driver_to_store_mi: Float.round(r.miles, 1)}
         {:driver_to_customer, r}, acc -> %{acc | driver_to_customer: r.line, driver_to_customer_mi: Float.round(r.miles, 1)}
       end)}
    end
  end

  defp count_legs(legs, worker_id) do
    Enum.reduce_while(legs, :ok, fn {_leg, key, _to}, :ok ->
      case count_route_call(key, worker_id, @pickup_route_calls) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp open_offer_route(order, worker, worker_point) do
    with :ok <- may_see_offer(order, worker),
         :ok <- count_route_call(order.id, worker.id) do
      store = pickup_location(order)
      store_point = store && {store.latitude, store.longitude}
      customer = dropoff_point(delivery_point(order.delivery_address), mock_order?(order))
      customer_point = customer && {customer.lat, customer.lng}
      # Keyed by the customer spot too: if it ever changed, a new line is looked up.
      line_key = {:line, order.id, customer_point}
      cached = cached_route_line(line_key)

      legs =
        [
          {:driver_to_store, worker_point, store_point},
          {:store_to_customer, if(is_nil(cached), do: store_point), customer_point}
        ]
        |> Enum.filter(fn {_name, from, to} -> from && to end)

      routes = road_routes(legs)
      driver = routes[:driver_to_store]
      store_line = cached || (routes[:store_to_customer] && routes[:store_to_customer].line)
      if is_nil(cached) and store_line, do: put_route_entry(line_key, store_line)

      {:ok,
       %{
         @no_route
         | driver_to_store: driver && driver.line,
           driver_to_store_mi: driver && Float.round(driver.miles, 1),
           store_to_customer: store_line
       }}
    end
  end

  defp may_see_offer(order, worker) do
    cond do
      mock_order?(order) and not Udo.Admin.AdminUsers.tester?(worker) -> {:error, :not_found}
      not online?(worker.id) -> {:error, :not_online}
      true -> :ok
    end
  end

  # Both legs at once, each at most 4 s: `%{leg => %{line:, miles:}}`.
  # A timeout, crash or Google error → nil, never a 500.
  defp road_routes([]), do: %{}

  defp road_routes(legs) do
    Udo.TaskSupervisor
    |> Task.Supervisor.async_stream_nolink(
      legs,
      fn {_name, from, to} ->
        case Geocoding.road_miles(from, to, polyline: true) do
          {:ok, %{polyline: line, miles: miles}} when is_binary(line) -> %{line: line, miles: miles * 1.0}
          _ -> nil
        end
      end,
      timeout: @route_timeout_ms,
      on_timeout: :kill_task
    )
    |> Enum.zip(legs)
    |> Map.new(fn
      {{:ok, route}, {name, _from, _to}} -> {name, route}
      {_timeout_or_crash, {name, _from, _to}} -> {name, nil}
    end)
  end

  # Entries are {key, written_at_s, value}. update_counter counts safely under concurrent calls.
  defp count_route_call(order_id, worker_id, limit \\ @route_calls_per_worker) do
    now = drop_old_route_entries()
    key = {:calls, order_id, worker_id}
    calls = :ets.update_counter(@route_table, key, {3, 1}, {key, now, 0})
    if calls <= limit, do: :ok, else: {:error, :rate_limited}
  end

  defp cached_route_line(key) do
    case :ets.lookup(@route_table, key) do
      [{_key, _at, line}] -> line
      [] -> nil
    end
  end

  defp put_route_entry(key, value) do
    :ets.insert(@route_table, {key, drop_old_route_entries(), value})
  end

  defp drop_old_route_entries do
    now = System.system_time(:second)
    :ets.select_delete(@route_table, [{{:_, :"$1", :_}, [{:<, :"$1", now - @route_ttl_s}], [true]}])
    now
  end

  defp forget_offer_routes(order_id) do
    if :ets.whereis(@route_table) != :undefined,
      do: :ets.match_delete(@route_table, {{:_, order_id, :_}, :_, :_})

    :ok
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
         # Matches only a found store: a bare `{brand, location}` also matched {:error, :no_store}.
         {%Udo.Brands.Brand{} = brand, location} <- mock_store(type) || {:error, :no_store},
         [_ | _] = lines <- mock_lines(type, brand) do
      subtotal = lines |> Enum.map(& &1["line_total"]) |> Udo.Money.sum()
      # A stubbed tax calculation: $0, marked "mock". No Stripe call and never a rate; mock
      # orders have no card hold and never record a Stripe tax transaction.
      tax = Udo.Money.zero()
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
          tax_details: %{"source" => "mock", "tax_cents" => 0},
          delivery_notes: @mock_note,
          delivery_address: mock_delivery(brand, location)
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

  # A fake spot near the store, with real road miles saved like a checkout does
  # (`Udo.Payments.Checkout.delivery_miles/2`), so the offer shows and pays real miles.
  defp mock_delivery(brand, location) do
    delivery = %{
      "street" => "[MOCK] 100 Test St",
      "city" => location.city,
      "latitude" => location.latitude + 0.015,
      "longitude" => location.longitude + 0.015
    }

    case Udo.Payments.Checkout.delivery_miles(brand.id, delivery) do
      miles when is_number(miles) -> Map.put(delivery, "road_miles", miles)
      nil -> delivery
    end
  end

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

    # Going offline forgets the worker's ✕ declines: the next shift shows everything again.
    if not online?, do: clear_declines(user_id)
    :ok
  end
end
