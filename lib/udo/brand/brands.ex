defmodule Udo.Brands do
  @moduledoc "Brands context."
  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Brands.{Brand, BrandLocation}
  alias Udo.Geofencing
  alias Udo.Upload.UploadImage
  require Logger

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

  # Like Go: if there are no active polygons, don't filter at all.
  defp maybe_filter_by_polygons(brands, false), do: brands
  defp maybe_filter_by_polygons([], _), do: []

  defp maybe_filter_by_polygons(brands, true) do
    case Geofencing.list_active_polygons() do
      [] ->
        brands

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
