defmodule Udo.Brands do
  @moduledoc "Brands context."
  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Brands.{Brand, BrandLocation, BrandProduct}
  alias Udo.Products.Product
  alias Udo.Geofencing
  alias Udo.Upload.UploadImage
  require Logger

  @food_types ~w(restaurant localBusiness)

  @doc "Restaurants and local businesses: menus with options, not a grocery catalog."
  def food_store?(brand_type), do: brand_type in @food_types

  @doc "The brand types `food_store?/1` counts as food (for queries)."
  def food_types, do: @food_types

  # A short allow-list, so a new brand type never gets grocery prices by accident.
  @grocery_pricing_types ~w(grocery)

  @doc "Whether this brand type is priced by the /a/pricing grocery settings (`Udo.Payments.Checkout`)."
  def grocery_pricing?(brand_type), do: brand_type in @grocery_pricing_types

  @doc """
  Whether the apps keep this store's cart on the server (synced with the web).
  Grocery catalogs do; food stores stay on the phone until menu options are
  priced by the server. One rule per store, so a cart is never mixed.
  """
  def server_cart?(brand_type), do: not food_store?(brand_type)

  @doc """
  Public brand listing for the iOS home screen (Grocery / Food / Drinks tabs).
  Port of GetBrands from the Go backend.

  Supported params (all optional):
    "type"                   - brand_type, e.g. "grocery"
    "filterByActivePolygons" - "true" keeps only brands with an active location inside an active polygon
    "lat", "lng", "maxDistance" - keeps only brands with an active location within maxDistance miles
  """
  def list_public_brands(params) do
    from(b in Brand, where: b.is_active == true, order_by: [asc: b.name])
    |> filter_type(params["type"])
    |> Repo.all()
    |> maybe_filter_by_polygons(params["filterByActivePolygons"] == "true")
    |> maybe_filter_by_distance(
      parse_float(params["lat"]),
      parse_float(params["lng"]),
      parse_float(params["maxDistance"])
    )
  end

  defp filter_type(query, type) when type in [nil, ""], do: query
  defp filter_type(query, type), do: where(query, [b], b.brand_type == ^type)

  # No active polygons means service is paused, so no brands are shown. This matches
  # the address/checkout check (the Go API showed everything here instead).
  defp maybe_filter_by_polygons(brands, false), do: brands
  defp maybe_filter_by_polygons([], _), do: []

  defp maybe_filter_by_polygons(brands, true) do
    case Geofencing.list_active_polygons() do
      [] ->
        []

      polygons ->
        keep_brands_with_location(brands, fn {lat, lng} ->
          Enum.any?(polygons, &Geofencing.point_in_polygon?(lat, lng, &1.coordinates))
        end)
    end
  end

  defp maybe_filter_by_distance([], _lat, _lng, _max), do: []

  defp maybe_filter_by_distance(brands, lat, lng, max)
       when is_number(lat) and is_number(lng) and is_number(max) and max > 0 do
    keep_brands_with_location(brands, fn {loc_lat, loc_lng} ->
      Geofencing.haversine_miles(lat, lng, loc_lat, loc_lng) <= max
    end)
  end

  defp maybe_filter_by_distance(brands, _lat, _lng, _max), do: brands

  defp keep_brands_with_location(brands, location_ok?) do
    brand_ids = Enum.map(brands, & &1.id)

    matching_ids =
      from(l in BrandLocation,
        where:
          l.brand_id in ^brand_ids and l.is_active == true and
            not is_nil(l.latitude) and not is_nil(l.longitude),
        select: {l.brand_id, l.latitude, l.longitude}
      )
      |> Repo.all()
      |> Enum.filter(fn {_id, lat, lng} -> location_ok?.({lat, lng}) end)
      |> MapSet.new(fn {id, _, _} -> id end)

    Enum.filter(brands, &MapSet.member?(matching_ids, &1.id))
  end

  @doc """
  Brands for the iOS TagHome screen, each with its nearby active locations.
  Port of GetSectionedBrands from the Go backend.

  Supported params (all optional):
    "tag"              - keeps only brands with this tag, e.g. "pizza".
                         For type "grocery" the tag is matched on products instead (see taggedItems).
    "type"             - brand_type, e.g. "restaurant"
    "lat", "lng"       - used to compute each location's distance (0.0 when missing)
    "radius"           - drops locations further than this many miles (default 25)

  Brands with no nearby location are still returned (for discovery).
  """
  def list_sectioned_brands(params) do
    type = params["type"]
    tag = params["tag"]
    lat = parse_float(params["lat"])
    lng = parse_float(params["lng"])

    radius =
      case parse_float(params["radius"]) do
        r when is_number(r) and r > 0 -> r
        _ -> 25.0
      end

    brands =
      from(b in Brand, where: b.is_active == true, order_by: [asc: b.name])
      |> filter_type(type)
      |> filter_tag(tag, type)
      |> Repo.all()

    brand_ids = Enum.map(brands, & &1.id)

    locations_by_brand =
      from(l in BrandLocation, where: l.brand_id in ^brand_ids and l.is_active == true)
      |> Repo.all()
      |> Enum.map(&tag_location(&1, lat, lng))
      |> Enum.filter(&(&1.distance <= radius))
      |> Enum.group_by(& &1.brand_id, &Map.delete(&1, :brand_id))

    grocery_tag? = type == "grocery" and tag not in [nil, ""]
    items_by_brand = if grocery_tag?, do: tagged_items_by_brand(brand_ids, tag), else: %{}

    brands
    # A grocery store only belongs on a tag page if it sells something with that tag.
    |> Enum.filter(&(not grocery_tag? or Map.has_key?(items_by_brand, &1.id)))
    |> Enum.map(fn b ->
      %{
        id: b.id,
        name: b.name,
        logoUrl: b.logo_url,
        bannerUrl: b.banner_url,
        carouselImages: b.carousel_images || [],
        imageTags: b.image_tags || %{},
        acceptOnlineOrders: b.accept_online_orders,
        locations: Map.get(locations_by_brand, b.id, []),
        # Empty for non-grocery brands; the app then shows one card for the brand.
        taggedItems: Map.get(items_by_brand, b.id, []),
        is_favorite: false
      }
    end)
  end

  # Available products with the tag, per brand (at most 50 each, like Go).
  defp tagged_items_by_brand(brand_ids, tag) do
    from(bp in BrandProduct,
      join: p in Product,
      on: p.id == bp.product_id,
      where: bp.brand_id in ^brand_ids and bp.is_available == true and ^tag in p.tags,
      order_by: [asc: p.name],
      select: {bp.brand_id, %{id: p.id, name: p.name, imageUrl: p.image_url, price: bp.price}}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), fn {_brand_id, item} ->
      Map.merge(item, %{price: Decimal.to_float(item.price), available: true})
    end)
    |> Map.new(fn {brand_id, items} -> {brand_id, Enum.take(items, 50)} end)
  end

  defp filter_tag(query, tag, _type) when tag in [nil, ""], do: query
  defp filter_tag(query, _tag, "grocery"), do: query
  defp filter_tag(query, tag, _type), do: where(query, [b], ^tag in b.tags)

  defp tag_location(loc, lat, lng) do
    distance =
      if is_number(lat) and is_number(lng) and is_number(loc.latitude) and is_number(loc.longitude) do
        Float.round(Geofencing.haversine_miles(lat, lng, loc.latitude, loc.longitude) * 1.0, 1)
      else
        0.0
      end

    %{
      brand_id: loc.brand_id,
      id: loc.id,
      name: loc.name,
      address: loc.address,
      city: loc.city,
      state: loc.state,
      distance: distance,
      deliveryEnabled: loc.delivery_enabled,
      pickupEnabled: loc.pickup_enabled,
      isActive: loc.is_active,
      formattedAddress:
        [loc.address, loc.city, loc.state, loc.zip_code]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join(", ")
    }
  end

  @doc """
  The admin tag list (metadata row with type "brand_tags") plus how many active
  brands use each tag. Port of GetBrandTags from the Go backend.
  """
  def list_brand_tags do
    values =
      case Repo.one(from(m in Udo.Metadata, where: m.type == "brand_tags", limit: 1)) do
        %{data: %{"values" => values}} when is_list(values) -> values
        _ -> []
      end

    counts =
      if values == [] do
        %{}
      else
        from(b in Brand,
          where: b.is_active == true and fragment("? && ?", b.tags, ^values),
          select: b.tags
        )
        |> Repo.all()
        |> List.flatten()
        |> Enum.frequencies()
      end

    %{values: values, counts: counts}
  end

  @doc "Removes the given urls from a brand's carousel images and their image tags."
  def remove_carousel_images(brand_id, urls) when is_list(urls) do
    case Repo.get(Brand, brand_id) do
      nil ->
        {:error, :not_found}

      brand ->
        images = brand.carousel_images || []
        remaining = Enum.reject(images, &(&1 in urls))

        brand
        |> Ecto.Changeset.change(
          carousel_images: remaining,
          image_tags: Map.drop(brand.image_tags || %{}, urls)
        )
        |> Repo.update()
        |> case do
          {:ok, updated} ->
            delete_unused_images(brand, updated)
            {:ok, length(images) - length(remaining)}

          error ->
            error
        end
    end
  end

  @doc "Sets a single image field (:logo_url or :banner_url) on a brand."
  def set_brand_image(brand_id, field, url) when field in [:logo_url, :banner_url] do
    case Repo.get(Brand, brand_id) do
      nil -> {:error, :not_found}
      brand ->
        with {:ok, updated} <- brand |> Ecto.Changeset.change(%{field => url}) |> Repo.update() do
          delete_unused_images(brand, updated)
          {:ok, updated}
        end
    end
  end

  @doc "Appends urls to the brand's carousel_images."
  def add_carousel_images(brand_id, urls) when is_list(urls) do
    case Repo.get(Brand, brand_id) do
      nil ->
        {:error, :not_found}

      brand ->
        brand
        |> Ecto.Changeset.change(carousel_images: (brand.carousel_images || []) ++ urls)
        |> Repo.update()
    end
  end

  @doc """
  Deletes R2 files the brand used before an update (`old`) but no longer uses (`new`),
  e.g. a removed carousel image or a replaced logo/banner. For a deleted brand, pass
  `%Brand{}` as `new` (after the delete) to clean up all of its images.

  A file is kept if the brand still uses it elsewhere (a carousel image dragged onto
  the banner) or any other brand uses it. Non-R2 URLs (old GCS images) are never touched.
  Failures are only logged; the brand update has already succeeded.
  """
  def delete_unused_images(%Brand{} = old, %Brand{} = new) do
    old
    |> image_urls()
    |> MapSet.difference(image_urls(new))
    |> Enum.filter(&UploadImage.r2_url?/1)
    |> Enum.reject(&image_url_in_use?/1)
    |> Enum.each(fn url ->
      case UploadImage.delete_url(url) do
        :ok -> Logger.info("Deleted unused image from R2: #{url}")
        {:error, reason} -> Logger.error("Could not delete #{url} from R2: #{inspect(reason)}")
      end
    end)
  end

  defp image_urls(%Brand{} = b) do
    [b.logo_url, b.banner_url | b.carousel_images || []]
    |> Enum.filter(&is_binary/1)
    |> MapSet.new()
  end

  defp image_url_in_use?(url) do
    Repo.exists?(
      from b in Brand,
        where: b.logo_url == ^url or b.banner_url == ^url or ^url in b.carousel_images
    )
  end

  defp parse_float(nil), do: nil

  defp parse_float(val) when is_binary(val) do
    case Float.parse(val) do
      {f, _} -> f
      :error -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Restaurant owners: a claim (/owner, /claimstore → Udo.Leads.claim_restaurant/1) becomes a
  # brand when the owner finishes setup on /merchant (create_owner_brand/3). Jay approves it on
  # /a/leads (approve_owner_brand/3), maybe attaching the owner to a brand that already exists,
  # and later turns it on (go_live/3). States, as /merchant shows them:
  #   waiting  - owner_approved_at empty
  #   approved - approved, the owner's location is off
  #   live     - the owner's location and the brand are on
  # The claim lead keeps `brand_id` and `location_id` (the owner's location) for /a/leads.
  # ---------------------------------------------------------------------------

  alias Udo.Accounts.User
  alias Udo.Admin.AdminProfile
  alias Udo.Brands.BrandSearch
  alias Udo.{Lead, Leads, Referrals}

  @owner_role "restaurant-owner"

  @doc """
  The owner finishes setup on /merchant: makes their brand (not active, no online orders) and
  its location, and sets their code. `lead` is their claim (its phone must be the user's);
  `attrs`: "street", "suite", "zip", "code", "terms" ("true"), and the picked address
  ("lat", "lng", "city", "address", optional). Profile names and contact email are only filled
  where empty. Returns `{:ok, brand}` or `{:error, :invalid, message}`.
  """
  def create_owner_brand(%User{} = user, %Lead{} = lead, attrs) do
    lead = Repo.reload(lead)
    street = attrs |> Map.get("street", "") |> to_string() |> String.trim() |> String.slice(0, 120)
    suite = attrs |> Map.get("suite", "") |> to_string() |> String.trim() |> String.slice(0, 30)
    zip = (lead.data["zip"] || to_string(attrs["zip"])) |> String.trim()

    cond do
      Leads.phone_digits(user.phone) != lead.phone -> {:error, :invalid, "This claim is for a different phone number."}
      lead.data["setup_done_at"] -> {:error, :invalid, "This restaurant is already set up."}
      owned_brand(user) -> {:error, :invalid, "You already have a restaurant. Call Jay to add another."}
      street == "" -> {:error, :invalid, "Add your street address."}
      not Regex.match?(~r/^\d{5}$/, zip) -> {:error, :invalid, "Enter a 5-digit zip code."}
      attrs["terms"] != "true" -> {:error, :invalid, "Accept the merchant terms to continue."}
      true -> do_create_owner_brand(user, lead, Map.merge(attrs, %{"street" => street, "suite" => suite, "zip" => zip}))
    end
  end

  defp do_create_owner_brand(user, lead, attrs) do
    Repo.transaction(fn ->
      with {:ok, _user} <- set_owner_code(user, attrs["code"]),
           {:ok, brand} <-
             %Brand{}
             |> Brand.changeset(%{id: Brand.new_id(), name: lead.data["restaurant"], brand_type: "restaurant", is_active: false, accept_online_orders: false})
             |> Ecto.Changeset.put_change(:owner_user_id, user.id)
             |> Repo.insert(),
           {:ok, location} <-
             %BrandLocation{}
             |> BrandLocation.changeset(%{
               id: Brand.new_id(),
               brand_id: brand.id,
               brand_type: "restaurant",
               name: brand.name,
               address: street_line(attrs["street"], attrs["suite"]),
               city: blank_nil(attrs["city"]) || lead.data["city"],
               state: Leads.state_for_zip(attrs["zip"]),
               zip_code: attrs["zip"],
               country: "US",
               latitude: to_float(attrs["lat"]) || to_float(lead.data["lat"]),
               longitude: to_float(attrs["lng"]) || to_float(lead.data["lng"]),
               is_active: false
             })
             |> Repo.insert(),
           {:ok, _lead} <-
             Leads.update_claim(lead, %{
               "brand_id" => brand.id,
               "location_id" => location.id,
               "street" => attrs["street"],
               "suite" => attrs["suite"],
               "zip" => attrs["zip"],
               "terms_version" => UdoWeb.MerchantTerms.version(),
               "terms_agreed_at" => :now,
               "setup_done_at" => :now
             }) do
        fill_profile(user.id, lead)
        Logger.info("[brands] owner brand created brand=#{brand.id} user=#{user.id}")
        brand
      else
        {:error, :invalid, message} -> Repo.rollback(message)
        {:error, rule} when is_atom(rule) -> Repo.rollback(Referrals.error_message(rule))
        {:error, %Ecto.Changeset{}} -> Repo.rollback("Couldn't save. Please try again.")
      end
    end)
    |> case do
      {:ok, brand} -> {:ok, brand}
      {:error, message} -> {:error, :invalid, message}
    end
  end

  # The code the owner picked in setup. Their own current code is fine as is.
  defp set_owner_code(user, code) do
    code = code |> to_string() |> String.trim() |> String.upcase()

    cond do
      code == "" -> {:error, :invalid, "Pick your code."}
      code == user.referral_code -> {:ok, user}
      true -> Referrals.change_code(user, code, admin: true)
    end
  end

  # Names and contact email from the claim, only where the profile has none. The login email
  # (users.email, from Supabase) is never touched.
  defp fill_profile(user_id, lead) do
    {first, last} = split_name(lead.name)
    Repo.insert(%Udo.Accounts.Profile{id: user_id}, on_conflict: :nothing, conflict_target: :id)

    from(p in AdminProfile,
      where: p.id == ^user_id,
      update: [
        set: [
          first_name: fragment("coalesce(nullif(?, ''), ?)", p.first_name, ^first),
          last_name: fragment("coalesce(nullif(?, ''), ?)", p.last_name, ^last),
          email: fragment("coalesce(nullif(?, ''), ?)", p.email, ^lead.email)
        ]
      ]
    )
    |> Repo.update_all([])

    :ok
  end

  @doc ~S(One "Your name" box → first and last: split at the first space. "Maria de la Cruz" → {"Maria", "de la Cruz"}.)
  def split_name(name) do
    case name |> to_string() |> String.trim() |> String.split(" ", parts: 2, trim: true) do
      [first, last] -> {first, String.trim(last)}
      [first] -> {first, nil}
      [] -> {nil, nil}
    end
  end

  defp street_line(street, suite) when suite in [nil, ""], do: street
  defp street_line(street, suite), do: "#{street}, #{suite}"

  defp blank_nil(v) when v in [nil, ""], do: nil
  defp blank_nil(v), do: v

  defp to_float(v) when is_float(v), do: v
  defp to_float(v) when is_integer(v), do: v * 1.0

  defp to_float(v) when is_binary(v) do
    case Float.parse(v) do
      {f, _} -> f
      :error -> nil
    end
  end

  defp to_float(_), do: nil

  @doc "The brand the user owns (nil if none). One per owner for now."
  def owned_brand(nil), do: nil

  def owned_brand(%User{id: id}),
    do: Repo.one(from b in Brand, where: b.owner_user_id == ^id, order_by: [desc: b.inserted_at], limit: 1)

  @doc """
  What /merchant shows for an owner: `%{brand, location, lead, state}` (`state` is :waiting,
  :approved or :live), or nil when the user owns no brand. The location is the owner's own
  (the claim's `location_id`), else the brand's first one.
  """
  def owner_view(user) do
    case owned_brand(user) do
      nil ->
        nil

      brand ->
        lead = claim_for_brand(brand.id)
        location = owner_location(brand, lead)
        %{brand: brand, location: location, lead: lead, state: owner_state(brand, location)}
    end
  end

  defp owner_state(%Brand{owner_approved_at: nil}, _location), do: :waiting
  defp owner_state(%Brand{is_active: true}, %BrandLocation{is_active: true}), do: :live
  defp owner_state(_brand, _location), do: :approved

  defp claim_for_brand(brand_id) do
    Repo.one(
      from l in Lead,
        where: l.source == "seat_claim" and fragment("?->>'brand_id'", l.data) == ^brand_id,
        order_by: [desc: l.inserted_at],
        limit: 1
    )
  end

  defp owner_location(brand, lead) do
    (lead && lead.data["location_id"] && Repo.get_by(BrandLocation, id: lead.data["location_id"], brand_id: brand.id)) ||
      Repo.one(from l in BrandLocation, where: l.brand_id == ^brand.id, order_by: [asc: l.inserted_at], limit: 1)
  end

  @doc "A location's address in one line: \"412 H St NE, Unit 2 · Washington, DC 20002\"."
  def location_address(nil), do: ""

  def location_address(%BrandLocation{} = l) do
    place = [l.city, [l.state, l.zip_code] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(", ")
    [l.address, place] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")
  end

  @doc """
  "Edit store details" on /merchant: the owner fixes their location's street and suite, and the
  name until Jay approves. Returns `{:ok, location}` or `{:error, :invalid, message}`.
  """
  def update_owner_store(%User{} = user, attrs) do
    case owner_view(user) do
      %{brand: brand, location: %BrandLocation{} = location, lead: lead} ->
        street = attrs["street"] |> to_string() |> String.trim() |> String.slice(0, 120)
        suite = attrs["suite"] |> to_string() |> String.trim() |> String.slice(0, 30)
        name = if is_nil(brand.owner_approved_at) and Map.has_key?(attrs, "name"), do: Leads.clean_name(attrs["name"])

        cond do
          street == "" -> {:error, :invalid, "Add your street address."}
          name == "" -> {:error, :invalid, "Add your restaurant's name."}
          Regex.match?(~r/\b\d{5}(-\d{4})?$/, street) -> {:error, :invalid, "Leave out the city, state and zip. They're already saved."}
          true ->
            if name, do: brand |> Ecto.Changeset.change(name: name) |> Repo.update!()

            location
            |> Ecto.Changeset.change(Map.merge(%{address: street_line(street, suite)}, if(name, do: %{name: name}, else: %{})))
            |> Repo.update()
            |> case do
              {:ok, location} ->
                # The setup box's street and suite live on the claim too: keep them the same.
                lead && Leads.update_claim(lead, %{"street" => street, "suite" => suite})
                {:ok, location}

              {:error, _} ->
                {:error, :invalid, "Couldn't save. Please try again."}
            end
        end

      _ ->
        {:error, :invalid, "You don't have a restaurant yet."}
    end
  end

  # -- /a/leads --

  @doc """
  Owner brands for /a/leads, newest claim first: `[%{brand, location, lead, owner, state,
  referral_problem}]`. `:waiting` lists the ones Jay hasn't approved; `:approved` the rest
  (approved and live), for Go live and Change owner.
  """
  def owner_brands(which) when which in [:waiting, :approved] do
    query = from(b in Brand, where: not is_nil(b.owner_user_id), order_by: [desc: b.inserted_at])

    query =
      if which == :waiting,
        do: where(query, [b], is_nil(b.owner_approved_at)),
        else: where(query, [b], not is_nil(b.owner_approved_at))

    for brand <- Repo.all(query) do
      lead = claim_for_brand(brand.id)
      location = owner_location(brand, lead)
      owner = Repo.get(User, brand.owner_user_id)

      %{
        brand: brand,
        location: location,
        lead: lead,
        owner: owner,
        state: owner_state(brand, location),
        referral_problem: owner && lead && Referrals.restaurant_referral_problem(owner, lead.data["ref"])
      }
    end
  end

  @doc """
  Brands already in the system with a name like `name`, for "Attach owner to this brand" on
  the Approve screen. Any brand, live or not (hand-pushed brands may have no location or zip,
  so it matches by name, not zip). Brands with a location in `zip` come first. Each:
  `%{brand, location (in that zip, or nil), locations (count)}`. `except` is left out.
  """
  def similar_brands(name, zip, except \\ nil) do
    words =
      name
      |> to_string()
      |> String.downcase()
      |> String.replace(~r/['’`]/u, "")
      |> String.split(~r/[^[:alnum:]]+/u, trim: true)
      |> Enum.reject(&(&1 in ~w(the and of)))

    terms =
      [Enum.join(words), words |> Enum.take(2) |> Enum.join(), List.first(words)]
      |> Enum.reject(&(is_nil(&1) or String.length(&1) < 4))
      |> Enum.uniq()

    if terms == [] do
      []
    else
      brands =
        Brand
        |> where([b], b.id != ^(except || ""))
        |> BrandSearch.filter(terms)
        |> BrandSearch.rank(terms)
        |> limit(10)
        |> Repo.all()

      locations = Repo.all(from l in BrandLocation, where: l.brand_id in ^Enum.map(brands, & &1.id))
      by_brand = Enum.group_by(locations, & &1.brand_id)

      brands
      |> Enum.map(fn b ->
        mine = Map.get(by_brand, b.id, [])
        %{brand: b, location: Enum.find(mine, &(&1.zip_code == zip)), locations: length(mine)}
      end)
      |> Enum.sort_by(&is_nil(&1.location))
    end
  end

  @doc """
  Jay approves an owner on /a/leads. `opts`:
    * `:attach_to` - id of an existing brand to give the owner instead (the pending brand is
      deleted; it was never live). Refused when that brand has another owner.
    * `:location` - "keep" or "owner", when that brand already has a location in the owner's
      zip: keep its address, or replace it with the owner's.
    * `:code` - a new code for the owner (Jay checks it before cards are printed).
    * `:city`, `:state` - checked on the call, saved on the location.
  Then the owner gets the restaurant-owner role, a missing map point is looked up, and the
  claim's `ref` is credited (one referral per person: an earlier one wins).
  Returns `{:ok, brand}` or `{:error, :invalid, message}`.
  """
  def approve_owner_brand(brand_id, admin, opts \\ []) do
    Repo.transaction(fn ->
      with %Brand{owner_user_id: owner_id, owner_approved_at: nil} = pending when not is_nil(owner_id) <-
             Repo.get(Brand, brand_id) || {:error, "Brand not found."},
           %User{} = owner <- Repo.get(User, owner_id) || {:error, "The owner's account is gone."},
           lead = claim_for_brand(pending.id),
           location = owner_location(pending, lead),
           {:ok, location} <- set_city_state(location, opts),
           {:ok, brand, location} <- attach_or_keep(pending, location, owner, opts),
           :ok <- maybe_change_code(owner, opts[:code], admin) do
        brand = brand |> Ecto.Changeset.change(owner_user_id: owner.id, owner_approved_at: now()) |> Repo.update!()
        lead && Leads.update_claim(lead, %{"brand_id" => brand.id, "location_id" => location && location.id})
        add_owner_role(owner.id)
        {brand, location, lead, owner}
      else
        %Brand{} -> Repo.rollback("This restaurant isn't waiting for approval.")
        {:error, message} when is_binary(message) -> Repo.rollback(message)
        {:error, :invalid, message} -> Repo.rollback(message)
        {:error, rule} when is_atom(rule) -> Repo.rollback(Referrals.error_message(rule))
      end
    end)
    |> case do
      {:ok, {brand, location, lead, owner}} ->
        Logger.info("[brands] owner approved brand=#{brand.id} user=#{owner.id} admin=#{admin && admin.id}")
        after_approve(location, lead, owner)
        {:ok, brand}

      {:error, message} ->
        {:error, :invalid, message}
    end
  end

  defp set_city_state(nil, _opts), do: {:ok, nil}

  defp set_city_state(location, opts) do
    changes =
      %{city: blank_nil(opts[:city]), state: opts[:state] && opts[:state] |> String.trim() |> String.upcase() |> blank_nil()}
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

    location |> Ecto.Changeset.change(changes) |> Repo.update()
  end

  defp attach_or_keep(pending, location, owner, opts) do
    case opts[:attach_to] not in [nil, ""] && Repo.get(Brand, opts[:attach_to]) do
      false ->
        {:ok, pending, location}

      nil ->
        {:error, "That brand is gone."}

      %Brand{owner_user_id: other} when other not in [nil] and other != owner.id ->
        {:error, "That brand already has another owner. Use Change owner on it first."}

      target ->
        existing = location && Repo.one(from l in BrandLocation, where: l.brand_id == ^target.id and l.zip_code == ^location.zip_code, limit: 1)

        location =
          cond do
            is_nil(location) ->
              nil

            is_nil(existing) ->
              location |> Ecto.Changeset.change(brand_id: target.id, brand_type: target.brand_type, name: target.name) |> Repo.update!()

            opts[:location] == "owner" ->
              Repo.delete!(location)

              existing
              |> Ecto.Changeset.change(address: location.address, city: location.city || existing.city, state: location.state || existing.state, latitude: location.latitude, longitude: location.longitude)
              |> Repo.update!()

            true ->
              Repo.delete!(location)
              existing
          end

        Repo.delete!(pending)
        {:ok, target, location}
    end
  end

  defp maybe_change_code(_owner, code, _admin) when code in [nil, ""], do: :ok

  defp maybe_change_code(owner, code, admin) do
    if String.upcase(String.trim(code)) == Repo.get!(User, owner.id).referral_code do
      :ok
    else
      case Referrals.admin_change_code(owner.id, code, admin, "Changed when approving the restaurant") do
        {:ok, _} -> :ok
        error -> error
      end
    end
  end

  # Outside the transaction: a Google lookup and the referral credit can't undo the approval.
  defp after_approve(location, lead, owner) do
    if location && is_nil(location.latitude) do
      case Udo.Geocoding.geocode_text(location_address(location) |> String.replace(" · ", ", ")) do
        {:ok, %{lat: lat, lng: lng}} -> location |> Ecto.Changeset.change(latitude: lat, longitude: lng) |> Repo.update()
        _ -> Logger.info("[brands] no map point for location=#{location.id}")
      end
    end

    owner = Repo.get!(User, owner.id)

    if lead do
      case Referrals.record_restaurant_referral(owner, lead.data["ref"]) do
        "already_referred" -> Leads.update_claim(lead, %{"referral_note" => "already_referred"})
        _ -> :ok
      end
    end

    Referrals.credit_pending_drivers(owner)
  rescue
    e -> Logger.error("[brands] after approve failed user=#{owner.id}: #{Exception.message(e)}")
  end

  @doc """
  /a/leads "Change owner": a manager claimed, the real owner is someone else. Finds the account
  by `phone` (they must have logged in once), moves the brand, the restaurant-owner role and the
  code (Udo.Referrals.move_code/2: printed cards keep working and now credit the new owner).
  Returns `{:ok, brand}` or `{:error, :invalid, message}`.
  """
  def change_brand_owner(brand_id, phone, admin) do
    with %Brand{owner_user_id: old_id} = brand when not is_nil(old_id) <- Repo.get(Brand, brand_id) || {:error, "Brand not found."},
         digits when is_binary(digits) <- Leads.phone_digits(phone) || {:error, "Enter a 10-digit phone number."},
         %User{} = new_owner <- Repo.get_by(User, phone: "+1" <> digits) || {:error, "No account with that phone. They need to log in once first."},
         true <- new_owner.id != old_id || {:error, "That's already the owner."},
         :ok <- if(owned_brand(new_owner), do: {:error, "That person already owns a restaurant."}, else: :ok),
         old_owner = Repo.get!(User, old_id),
         {:ok, %{lost: lost}} <- Referrals.move_code(old_owner, new_owner) do
      brand = brand |> Ecto.Changeset.change(owner_user_id: new_owner.id) |> Repo.update!()
      remove_owner_role(old_id)
      if brand.owner_approved_at, do: add_owner_role(new_owner.id)
      Referrals.credit_pending_drivers(Repo.get!(User, new_owner.id))

      Logger.info(
        "[brands] owner changed brand=#{brand.id} from=#{old_id} to=#{new_owner.id} admin=#{admin && admin.id} lost_codes=#{inspect(lost)}"
      )

      {:ok, brand}
    else
      %Brand{} -> {:error, :invalid, "This brand has no owner yet."}
      {:error, message} when is_binary(message) -> {:error, :invalid, message}
      {:error, _} -> {:error, :invalid, "Couldn't move the code. Please try again."}
    end
  end

  @doc """
  /a/leads "Go live": turns the owner's location on (and the brand, with online orders), or
  off. Only that location: a chain's other locations are not touched, and the brand stays on
  while any of its locations is on. Returns `{:ok, brand}` or `{:error, :invalid, message}`.
  """
  def go_live(brand_id, live?) do
    with %Brand{owner_approved_at: %DateTime{}} = brand <- Repo.get(Brand, brand_id) || {:error, "Brand not found."},
         %BrandLocation{} = location <- owner_location(brand, claim_for_brand(brand.id)) || {:error, "This brand has no location."} do
      Repo.transaction(fn ->
        location |> Ecto.Changeset.change(is_active: live?) |> Repo.update!()

        others_on? =
          Repo.exists?(from l in BrandLocation, where: l.brand_id == ^brand.id and l.id != ^location.id and l.is_active == true)

        brand_on? = live? or others_on?
        brand |> Ecto.Changeset.change(is_active: brand_on?, accept_online_orders: brand_on?) |> Repo.update!()
      end)
      |> case do
        {:ok, brand} ->
          Logger.info("[brands] go_live brand=#{brand.id} location=#{location.id} live=#{live?}")
          {:ok, brand}

        {:error, _} ->
          {:error, :invalid, "Couldn't save. Please try again."}
      end
    else
      %Brand{} -> {:error, :invalid, "Approve the owner first."}
      {:error, message} -> {:error, :invalid, message}
    end
  end

  defp add_owner_role(user_id) do
    Repo.insert(%Udo.Accounts.Profile{id: user_id}, on_conflict: :nothing, conflict_target: :id)

    from(p in AdminProfile,
      where: p.id == ^user_id and not fragment("? = ANY(coalesce(?, '{}'::text[]))", ^@owner_role, p.roles),
      update: [set: [roles: fragment("array_append(coalesce(?, '{}'::text[]), ?)", p.roles, ^@owner_role)]]
    )
    |> Repo.update_all([])
  end

  defp remove_owner_role(user_id) do
    from(p in AdminProfile,
      where: p.id == ^user_id,
      update: [set: [roles: fragment("array_remove(?, ?)", p.roles, ^@owner_role)]]
    )
    |> Repo.update_all([])
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
