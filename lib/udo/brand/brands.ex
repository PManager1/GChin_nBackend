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

  @doc "Whether this brand type is priced by the /admin/pricing grocery settings (`Udo.Payments.Checkout`)."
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
end
