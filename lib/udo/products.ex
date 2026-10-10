defmodule Udo.Products do
  import Ecto.Query

  alias Udo.Repo
  alias Udo.Products.Product
  alias Udo.Brands.{BrandAisle, BrandProduct}
  alias Udo.Upload.UploadImage
  require Logger


  alias Udo.Products.Category

  def list_categories do
    from(c in Category, order_by: [asc: c.name])
    |> Repo.all()
  end



   def list_store_items_by_aisle(brand_id) do
    from(bp in BrandProduct,
      join: p in Product, on: p.id == bp.product_id,
      left_join: c in Udo.Products.Category, on: c.id == p.category_id,
      where: bp.brand_id == ^brand_id,
      where: bp.is_available == true,
      where: is_nil(p.discontinued_at),
      # Stable order, so aisles and items don't move around between visits.
      order_by: [asc: p.name, asc: p.id],
      select: %{
        # category: p.category_id,
        category: coalesce(c.name, p.category_id),
        product_id: p.id,
        name: p.name,
        description: p.description,
        price: bp.price,
        image_url: p.image_url,
        tags: p.tags
      }
    )
    |> Repo.all()
    |> Enum.map(fn item ->
      %{item | price: item.price && Decimal.to_float(item.price)}
    end)
    |> Enum.group_by(&if(&1.category in [nil, ""], do: "Other", else: &1.category))
    |> Enum.sort_by(fn {category, _items} -> category end)
    |> Enum.map(fn {category, items} ->
      %{category: category, items: Enum.map(items, &Map.delete(&1, :category))}
    end)
  end



  @doc """
  Catalog facts an order line needs, by product id: `%{id => %{sold_by_weight:, unit:}}`.
  """
  def line_info(product_ids) do
    case product_ids |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() do
      [] ->
        %{}

      ids ->
        from(p in Product,
          where: p.id in ^ids,
          select: {p.id, %{sold_by_weight: p.sold_by_weight, unit: p.unit_of_measure}}
        )
        |> Repo.all()
        |> Map.new()
    end
  end

  @doc """
  What a cart line may hold: products on `brand_id`'s shelf that are available
  and not discontinued, keyed by both the catalog id and the shelf id, so a line
  can name either. Shared by the cart, checkout and reorder.
  """
  def cart_rows(_brand_id, []), do: %{}

  def cart_rows(brand_id, ids) do
    ids = ids |> Enum.reject(&(&1 in [nil, ""])) |> Enum.map(&to_string/1) |> Enum.uniq()

    brand_id
    |> available_rows()
    |> where([bp, p], p.id in ^ids or bp.id in ^ids)
    |> Repo.all()
    |> Enum.flat_map(&[{&1.product_id, &1}, {&1.store_product_id, &1}])
    |> Map.new()
  end

  @doc "The one available product in the store with exactly this name (any case): `[row]`, `[]`, or two rows if ambiguous."
  def by_name(_brand_id, name) when name in [nil, ""], do: []

  def by_name(brand_id, name) do
    brand_id
    |> available_rows()
    |> where([_bp, p], fragment("lower(?)", p.name) == ^String.downcase(String.trim(name)))
    |> limit(2)
    |> Repo.all()
  end

  defp available_rows(brand_id) do
    from bp in BrandProduct,
      join: p in Product,
      on: p.id == bp.product_id,
      where: bp.brand_id == ^brand_id and bp.is_available == true and is_nil(p.discontinued_at),
      select: %{
        product_id: p.id,
        store_product_id: bp.id,
        name: p.name,
        description: p.description,
        price: bp.price,
        image_url: p.image_url,
        sold_by_weight: p.sold_by_weight,
        unit: p.unit_of_measure
      }
  end

  @doc """
  A product the shopper may offer instead: same store, available. Shaped for an
  order line's `"substitute"` (string keys, price as a two-decimal string), or nil.
  """
  def substitute(brand_id, product_id) do
    brand_id
    |> substitute_query()
    |> where([product: p], p.id == ^to_string(product_id))
    |> Repo.one()
    |> substitute_line()
  end

  @doc "This store's available products matching `q` by name, as substitute lines."
  def search_store(brand_id, q, limit \\ 20) do
    query = brand_id |> substitute_query() |> order_by([product: p], asc: p.name) |> limit(^limit)

    query =
      case q |> to_string() |> String.trim() |> String.replace(~r/[%_\\]/, "") do
        "" -> query
        term -> where(query, [product: p], ilike(p.name, ^"%#{term}%"))
      end

    query |> Repo.all() |> Enum.map(&substitute_line/1)
  end

  defp substitute_query(brand_id) do
    from(bp in BrandProduct,
      join: p in Product,
      as: :product,
      on: p.id == bp.product_id,
      left_join: a in BrandAisle,
      on: a.id == bp.brand_aisle_id,
      where: bp.brand_id == ^to_string(brand_id) and bp.is_available == true and is_nil(p.discontinued_at),
      select: %{
        product_id: p.id,
        name: p.name,
        brand: p.brand_name,
        unit_size: p.unit_size,
        unit: p.unit_of_measure,
        sold_by_weight: p.sold_by_weight,
        price: bp.price,
        image_url: p.image_url,
        aisle: a.name
      }
    )
  end

  defp substitute_line(nil), do: nil

  defp substitute_line(row) do
    %{
      "product_id" => row.product_id,
      "name" => row.name,
      "brand" => row.brand,
      "size" => row.unit_size && String.trim("#{Decimal.normalize(row.unit_size) |> Decimal.to_string(:normal)} #{row.unit}"),
      "unit" => row.unit,
      "sold_by_weight" => row.sold_by_weight == true,
      "unit_price" => Udo.Money.to_string(row.price),
      "image_url" => row.image_url,
      "aisle" => row.aisle
    }
  end

  @doc """
  What a shopper needs to find each product in this store: brand, size, aisle,
  barcode and photos, by product id.
  """
  def picking_info(brand_id, product_ids) do
    case product_ids |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() do
      [] -> %{}
      ids -> picking_info_query(brand_id, ids)
    end
  end

  defp picking_info_query(brand_id, ids) do
    from(p in Product,
      left_join: bp in BrandProduct,
      on: bp.product_id == p.id and bp.brand_id == ^brand_id,
      left_join: a in BrandAisle,
      on: a.id == bp.brand_aisle_id,
      where: p.id in ^ids,
      select:
        {p.id,
         %{
           brand: p.brand_name,
           unit_size: p.unit_size,
           unit_of_measure: p.unit_of_measure,
           aisle: a.name,
           upc: p.upc_barcode,
           image_url: p.image_url,
           images: p.images,
           store_images: bp.store_images
         }}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Fetches all products for a specific brand alongside master details, aisle name, and custom fields.
  """
  def list_brand_products(brand_id) do
    brand_products_query(brand_id) |> Repo.all()
  end

  @doc "One store item in the same shape as `list_brand_products/1`, or nil."
  def get_brand_product(brand_id, product_id) do
    brand_products_query(brand_id)
    |> where([bp], bp.product_id == ^product_id)
    |> Repo.one()
  end

  defp brand_products_query(brand_id) do
    from(bp in BrandProduct,
      where: bp.brand_id == ^brand_id,
      join: p in Product, on: p.id == bp.product_id,
      left_join: ba in BrandAisle, on: ba.id == bp.brand_aisle_id,
      select: %{
        id: p.id,
        name: p.name,
        description: p.description,
        image_url: p.image_url,
        tags: p.tags,
        images: p.images,
        price: bp.price,
        is_available: bp.is_available,
        store_images: bp.store_images,
        admin_note: bp.admin_note,
        aisle_name: ba.name
      }
    )
  end




# def update_brand_product(brand_id, product_id, params) do
#   bp = Repo.get_by!(BrandProduct, brand_id: brand_id, product_id: product_id)
#   p = Repo.get!(Product, product_id)

#   Repo.transaction(fn ->
#     # 1. Update Master Product (name, description, image)
#       product_changes = %{}
#       product_changes = if params["name"], do: Map.put(product_changes, :name, params["name"]), else: product_changes
#       product_changes = if params["description"], do: Map.put(product_changes, :description, params["description"]), else: product_changes
#       product_changes = if params["image_url"] || params["raw_image_url"], do: Map.put(product_changes, :image_url, params["image_url"] || params["raw_image_url"]), else: product_changes

#       if map_size(product_changes) > 0 do
#         p |> Ecto.Changeset.change(product_changes) |> Repo.update!()
#       end

#       # 2. Update Store Inventory (price, available, note)
#       bp_changes = %{}
#       bp_changes = if params["price"] != nil, do: Map.put(bp_changes, :price, parse_decimal(params["price"])), else: bp_changes
#       bp_changes = if params["available"] != nil, do: Map.put(bp_changes, :is_available, params["available"]), else: bp_changes
#       bp_changes = if params["adminNote"], do: Map.put(bp_changes, :admin_note, params["adminNote"]), else: bp_changes

#       if map_size(bp_changes) > 0 do
#         bp |> Ecto.Changeset.change(bp_changes) |> Repo.update!()
#       end
#     end)
#   end

  @doc """
  Partial update of a store item. Master product fields: name, description, images,
  raw_image_url. Store fields: price, available, category (aisle name; "Uncategorized"
  or "" takes it out of its aisle). Returns {:ok, item} (same shape as
  `get_brand_product/2`) or {:error, reason}; {:error, :unknown_category} when the store
  has no aisle with that name.

  `images` and `raw_image_url` keep the primary-image rule: exactly one image has
  isPrimary, and products.image_url is that image's url.
  """
  def update_brand_product(brand_id, product_id, params) do
    bp = Repo.get_by(BrandProduct, brand_id: brand_id, product_id: product_id)
    p = Repo.get(Product, product_id)

    aisle = if is_binary(params["category"]), do: find_aisle(brand_id, params["category"]), else: :keep

    cond do
      is_nil(p) ->
        {:error, "Product #{product_id} not found"}

      is_nil(bp) ->
        {:error, "BrandProduct for brand #{brand_id} not found"}

      aisle == :unknown ->
        {:error, :unknown_category}

      true ->
        product_changes =
          %{}
          |> put_if_string(:name, params["name"])
          |> put_if_string(:description, params["description"])
          |> Map.merge(image_changes(p, params))
          |> Map.merge(product_category_changes(aisle))

        bp_changes =
          %{}
          |> then(fn m ->
            case parse_decimal(params["price"]) do
              nil -> m
              price -> Map.put(m, :price, price)
            end
          end)
          |> then(fn m -> if is_boolean(params["available"]), do: Map.put(m, :is_available, params["available"]), else: m end)
          |> then(fn m -> if aisle == :keep, do: m, else: Map.put(m, :brand_aisle_id, aisle && aisle.id) end)

        result =
          Repo.transaction(fn ->
            if map_size(product_changes) > 0, do: p |> Ecto.Changeset.change(product_changes) |> Repo.update!()
            if map_size(bp_changes) > 0, do: bp |> Ecto.Changeset.change(bp_changes) |> Repo.update!()
            get_brand_product(brand_id, product_id)
          end)

        # Images dropped by this save (e.g. SUS-this's Delete buttons): remove their R2 files
        # once nothing else uses them. Runs after the commit so the in-use check sees the new state.
        with {:ok, _} <- result, %{images: new_images} <- product_changes do
          kept = MapSet.new([product_changes[:image_url] | Enum.map(new_images, & &1["url"])])

          [p.image_url | Enum.map(with_current_image(p, p.images), & &1["url"])]
          |> Enum.reject(&(is_nil(&1) or MapSet.member?(kept, &1)))
          |> delete_unused_images()
        end

        result
    end
  end

  defp put_if_string(map, key, val) when is_binary(val), do: Map.put(map, key, val)
  defp put_if_string(map, _key, _val), do: map

  # images / raw_image_url from a PATCH -> %{images, image_url} changes (or none).
  # A raw_image_url that isn't in the list is added as an imported image; either way it becomes primary.
  # When the PATCH adds new urls, the product's current image is kept (see with_current_image/2);
  # a PATCH that only removes urls is taken as-is so a deleted image stays deleted.
  defp image_changes(p, params) do
    has_images = is_list(params["images"])
    raw = params["raw_image_url"]

    if has_images or is_binary(raw) do
      images = if has_images, do: params["images"], else: p.images || []
      images = if adds_images?(p, images, raw), do: with_current_image(p, images), else: normalize_images(images)

      images =
        cond do
          not is_binary(raw) or raw == "" -> images
          # SUS sends the current raw_image_url with every save; only a different one moves to #1.
          raw == primary_url(images) -> images
          Enum.any?(images, &(&1["url"] == raw)) -> mark_primary(images, raw)
          true -> mark_primary(images ++ [new_image(raw, "imported")], raw)
        end

      %{images: images, image_url: primary_url(images)}
    else
      %{}
    end
  end

  @doc """
  Creates one item in a brand's store. params: name (required), description, price,
  category (aisle name), available. The master product (`prod_<slug>`) is reused if it
  already exists. Returns {:ok, item}, {:error, :name_required}, {:error, :already_in_store}.
  """
  def create_brand_product(brand_id, params) do
    name = (params["name"] || "") |> to_string() |> String.trim()

    if name == "" do
      {:error, :name_required}
    else
      product_id = "prod_" <> slugify(name)

      aisle =
        case find_aisle(brand_id, params["category"]) do
          %BrandAisle{} = found -> found
          _ -> nil
        end

      if Repo.get_by(BrandProduct, brand_id: brand_id, product_id: product_id) do
        {:error, :already_in_store}
      else
        now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
        # The customer gstore groups by products.category_id (not the aisle), so it must be set.
        category_id = aisle_category_id(aisle)

        Repo.transaction(fn ->
          case Repo.get(Product, product_id) do
            nil ->
              Repo.insert!(%Product{
                id: product_id,
                name: name,
                description: params["description"] || "",
                category_id: category_id,
                tags: [],
                images: [],
                inserted_at: now,
                updated_at: now
              })

            %Product{category_id: nil} = existing when not is_nil(category_id) ->
              existing |> Ecto.Changeset.change(%{category_id: category_id}) |> Repo.update!()

            _existing ->
              :ok
          end

          Repo.insert!(%BrandProduct{
            id: "#{brand_id}_#{product_id}",
            product_id: product_id,
            brand_id: brand_id,
            brand_aisle_id: aisle && aisle.id,
            price: parse_decimal(params["price"]) || Decimal.new(0),
            is_available: if(is_boolean(params["available"]), do: params["available"], else: true),
            store_images: [],
            admin_note: "",
            inserted_at: now,
            updated_at: now
          })

          get_brand_product(brand_id, product_id)
        end)
      end
    end
  end

  # The store's aisle with this name. nil for "Uncategorized" / blank, :unknown if none matches.
  defp find_aisle(brand_id, cat) when is_binary(cat) and cat not in ["", "Uncategorized"] do
    Repo.one(from a in BrandAisle, where: a.brand_id == ^brand_id and a.name == ^cat, limit: 1) || :unknown
  end

  defp find_aisle(_brand_id, _cat), do: nil

  # Moving an item to another aisle also moves it in the customer gstore, which groups by
  # products.category_id. Aisles with no known category leave it as it is.
  defp product_category_changes(%BrandAisle{} = aisle) do
    case aisle_category_id(aisle) do
      nil -> %{}
      id -> %{category_id: id}
    end
  end

  defp product_category_changes(_aisle), do: %{}

  # Category for a new item in this aisle: the aisle's own category_id, otherwise the one most
  # of its products use (imported aisles don't store category_id; their products do).
  defp aisle_category_id(nil), do: nil
  defp aisle_category_id(%BrandAisle{category_id: id}) when is_binary(id) and id != "", do: id

  defp aisle_category_id(%BrandAisle{id: aisle_id}) do
    from(bp in BrandProduct,
      join: p in Product, on: p.id == bp.product_id,
      where: bp.brand_aisle_id == ^aisle_id and not is_nil(p.category_id),
      group_by: p.category_id,
      order_by: [desc: count(p.id)],
      limit: 1,
      select: p.category_id
    )
    |> Repo.one()
  end

  @doc """
  Adds an uploaded image to a product's gallery. Existing images are always kept.
  The product's first app ("self_uploaded") photo goes to position #1 (it becomes the
  thumbnail); later ones are appended at the end. Returns {:ok, item}.
  """
  def add_product_image(brand_id, product_id, url, source) do
    case Repo.get(Product, product_id) do
      nil ->
        {:error, :not_found}

      p ->
        current = with_current_image(p, p.images)
        first_app_photo = source == "self_uploaded" and not Enum.any?(current, &(&1["source"] == "self_uploaded"))
        new = new_image(url, source)
        images = normalize_images(if first_app_photo, do: [new | current], else: current ++ [new])
        save_images!(p, images)
        {:ok, get_brand_product(brand_id, product_id)}
    end
  end

  @doc "Moves one of the product's images to position #1 and unhides it. Returns {:ok, item} or {:error, :not_found}."
  def set_primary_image(brand_id, product_id, url) do
    with %Product{} = p <- Repo.get(Product, product_id),
         images = with_current_image(p, p.images),
         true <- Enum.any?(images, &(&1["url"] == url)) do
      save_images!(p, mark_primary(images, url))
      {:ok, get_brand_product(brand_id, product_id)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Sets the whole gallery at once: `entries` is the desired order as [%{"url", "hidden"}].
  Only urls the product already has are used. Images left out are deleted, and their R2
  files are removed when no product or store uses them any more. Returns {:ok, item}.
  """
  def update_product_images(brand_id, product_id, entries) when is_list(entries) do
    with %Product{} = p <- Repo.get(Product, product_id),
         %{} <- get_brand_product(brand_id, product_id) do
      current = with_current_image(p, p.images)
      by_url = Map.new(current, &{&1["url"], &1})

      images =
        entries
        |> Enum.filter(&is_map/1)
        |> Enum.uniq_by(& &1["url"])
        |> Enum.flat_map(fn entry ->
          case by_url[entry["url"]] do
            nil -> []
            img -> [Map.put(img, "hidden", entry["hidden"] == true)]
          end
        end)
        |> normalize_images()

      kept = MapSet.new(images, & &1["url"])
      removed = current |> Enum.map(& &1["url"]) |> Enum.reject(&MapSet.member?(kept, &1))

      save_images!(p, images)
      # After the update, so the "still in use?" check no longer sees this product.
      delete_unused_images(removed)
      {:ok, get_brand_product(brand_id, product_id)}
    else
      _ -> {:error, :not_found}
    end
  end

  defp save_images!(p, images) do
    p |> Ecto.Changeset.change(%{images: images, image_url: primary_url(images)}) |> Repo.update!()
  end

  # Most imported products have their catalog image only in image_url (images is empty).
  # Put it in the list (first, as an imported image) before changing images, so it's never lost.
  defp with_current_image(%Product{image_url: current} = _p, images) when is_binary(current) and current != "" do
    images = normalize_images(images)

    if Enum.any?(images, &(&1["url"] == current)) do
      images
    else
      normalize_images([new_image(current, "imported") | images])
    end
  end

  defp with_current_image(_p, images), do: normalize_images(images)

  # True when the PATCH brings urls the product doesn't have yet.
  defp adds_images?(p, images, raw) do
    known = MapSet.new([p.image_url | Enum.map(normalize_images(p.images), & &1["url"])])
    sent = [raw | Enum.map(normalize_images(images), & &1["url"])]
    Enum.any?(sent, &(is_binary(&1) and &1 != "" and not MapSet.member?(known, &1)))
  end

  @doc """
  Removes a product from one brand's store. If no other store sells it, the master product is
  deleted too, and its photos are removed from Cloudflare R2 (only files nothing else uses;
  non-R2 urls are left alone). A product other stores still sell keeps its photos.
  Returns {:ok, %{id: product_id, images_deleted: n}} or {:error, :not_found}.
  """
  def delete_brand_product(brand_id, product_id) do
    result =
      Repo.transaction(fn ->
        case Repo.get_by(BrandProduct, brand_id: brand_id, product_id: product_id) do
          nil ->
            Repo.rollback(:not_found)

          bp ->
            Repo.delete!(bp)
            store_urls = image_list_urls(bp.store_images)

            # Still sold by another store: keep the master product and its photos.
            if Repo.exists?(from x in BrandProduct, where: x.product_id == ^product_id) do
              store_urls
            else
              case Repo.get(Product, product_id) do
                nil ->
                  store_urls

                p ->
                  Repo.delete!(p)
                  [p.image_url | image_list_urls(p.images)] ++ store_urls
              end
            end
        end
      end)

    with {:ok, urls} <- result do
      # After the commit, so the "still in use?" check no longer sees the deleted rows.
      {:ok, %{id: product_id, images_deleted: delete_unused_images(urls)}}
    end
  end

  defp new_image(url, source),
    do: %{"url" => url, "source" => source, "hidden" => false, "isPrimary" => false, "size" => "original", "version" => ""}

  # Gallery order = array order. String keys, a url on every image, default "imported" source
  # and hidden false. isPrimary is derived: true only on the first image that isn't hidden
  # (position #1, the thumbnail customers see). Never reorders.
  defp normalize_images(images) do
    {out, _} =
      (images || [])
      |> Enum.filter(&is_map/1)
      |> Enum.map(fn img -> Map.new(img, fn {k, v} -> {to_string(k), v} end) end)
      |> Enum.filter(fn img -> is_binary(img["url"]) and img["url"] != "" end)
      |> Enum.uniq_by(& &1["url"])
      |> Enum.map_reduce(false, fn img, found ->
        hidden = img["hidden"] == true
        primary = not found and not hidden

        img =
          img
          |> Map.put_new("source", "imported")
          |> Map.put("hidden", hidden)
          |> Map.put("isPrimary", primary)

        {img, found or primary}
      end)

    out
  end

  # Moves `url` to position #1 and unhides it.
  defp mark_primary(images, url) do
    {match, rest} = Enum.split_with(normalize_images(images), &(&1["url"] == url))
    normalize_images(Enum.map(match, &Map.put(&1, "hidden", false)) ++ rest)
  end

  defp primary_url(images) do
    case Enum.find(images, & &1["isPrimary"]) do
      nil -> nil
      img -> img["url"]
    end
  end

  @doc false
  def slug(text), do: slugify(text || "")




# def list_items_by_category(brand_id, category_label, subcategory \\ nil) do
# def list_items_by_category(brand_id, category_key, subcategory \\ nil) do
#   base =
#     from(bp in BrandProduct,
#       join: p in Product, on: p.id == bp.product_id,
#       where: bp.brand_id == ^brand_id,
#       where: bp.is_available == true,
#       where: is_nil(p.discontinued_at),
#       where: fragment("lower(?) = lower(?)", p.category_id, ^category_key)
#     )

#   query =
#     case subcategory do
#       sub when is_binary(sub) and sub != "" ->
#         like = "%#{sub}%"

#         from [bp, p] in base,
#           where:
#             fragment("? ILIKE ?", p.description, ^like) or
#               fragment("EXISTS (SELECT 1 FROM unnest(?) AS t WHERE t ILIKE ?)", p.tags, ^like)

#       _ ->
#         base
#     end

#   query
#   |> select([bp, p], %{name: p.name, description: p.description, price: bp.price, image_url: p.image_url})
#   |> Repo.all()
#   |> Enum.map(fn item -> %{item | price: item.price && Decimal.to_float(item.price)} end)
# end


# Replace list_items_by_category/3 in lib/udo/products.ex with this.
# Third arg is now a list of search terms (a single string still works).
# Matches product NAME, description, or tags against ANY of the terms.

def list_items_by_category(brand_id, category_key, terms \\ []) do
  base =
    from(bp in BrandProduct,
      join: p in Product, on: p.id == bp.product_id,
      where: bp.brand_id == ^brand_id,
      where: bp.is_available == true,
      where: is_nil(p.discontinued_at),
      where: fragment("lower(?) = lower(?)", p.category_id, ^category_key)
    )

  terms =
    terms
    |> List.wrap()
    |> Enum.map(&String.trim(to_string(&1)))
    |> Enum.reject(&(&1 == ""))

  query =
    case terms do
      [] ->
        base

      terms ->
        likes = Enum.map(terms, &"%#{&1}%")

        from [bp, p] in base,
          where:
            fragment("? ILIKE ANY(?)", p.name, type(^likes, {:array, :string})) or
              fragment("? ILIKE ANY(?)", p.description, type(^likes, {:array, :string})) or
              fragment(
                "EXISTS (SELECT 1 FROM unnest(?) AS t WHERE t ILIKE ANY(?))",
                p.tags,
                type(^likes, {:array, :string})
              )
    end

  query
  |> select([bp, p], %{product_id: p.id, name: p.name, description: p.description, price: bp.price, image_url: p.image_url})
  |> Repo.all()
  |> Enum.map(fn item -> %{item | price: item.price && Decimal.to_float(item.price)} end)
end




  @doc """
  Imports uploaded product JSON array into `products`, `brand_aisles`, and `brand_products` tables.
  """
  def import_products(%{"aisles" => aisles}, brand_id) when is_list(aisles) do
    Repo.transaction(fn ->
      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      total_items =
        Enum.reduce(aisles, 0, fn aisle_data, count_acc ->
          category_name = aisle_data["category"] || aisle_data["name"] || "General"
          category_id = aisle_data["category_id"]
          items = aisle_data["items"] || []
          aisle_id = "aisle_#{brand_id}_#{slugify(category_name)}"

          cond do
            is_nil(category_id) or category_id == "" ->
              Repo.rollback({:missing_category, category_name})

            is_nil(Repo.get(Category, category_id)) ->
              Repo.rollback({:invalid_category, category_id})

            true ->
              :ok
          end

          # 1. Upsert store aisle
          aisle =
            Repo.insert!(
              %BrandAisle{id: aisle_id, brand_id: brand_id, name: category_name, category_id: category_id},
              on_conflict: {:replace, [:name, :category_id, :updated_at]},
              conflict_target: :id
            )

          # 2. Upsert master products and retailer inventory links
          Enum.each(items, fn item ->
            product_id = "prod_" <> slugify(item["name"])
            image_url = item["raw_image_url"] || item["image_url"] || item["imageUrl"]
            sold_by_weight = sold_by_weight_flag(item)
            warn_missing_weight_flag(product_id, item, sold_by_weight)

            # Full master record insert into `products` table
            Repo.insert!(
              %Product{
                id: product_id,
                name: item["name"],
                description: item["description"] || "",
                image_url: image_url,
                upc_barcode: item["upc_barcode"] || item["upc"] || item["barcode"],
                brand_name: item["brand_name"] || item["manufacturer"] || item["brand"],
                # category_id: item["category_id"],
                category_id: category_id, # <-- CHANGED HERE (drops item["..."])
                pack_count: parse_integer(item["pack_count"]),
                unit_size: parse_decimal(item["unit_size"]),
                unit_of_measure: item["unit_of_measure"] || item["uom"],
                sold_by_weight: sold_by_weight == true,
                tags: item["tags"] || [],
                images: item["images"] || [],
                inserted_at: now,
                updated_at: now
              },
              on_conflict: {:replace, [
                :name,
                :description,
                :image_url,
                :upc_barcode,
                :brand_name,
                :category_id,
                :pack_count,
                :unit_size,
                :unit_of_measure,
                :tags,
                :images,
                :updated_at
              ] ++ if(is_nil(sold_by_weight), do: [], else: [:sold_by_weight])},
              conflict_target: :id
            )

            # Store inventory record in `brand_products` table
            Repo.insert!(
              %BrandProduct{
                id: "#{brand_id}_#{product_id}",
                product_id: product_id,
                brand_id: brand_id,
                brand_aisle_id: aisle.id,
                price: parse_decimal(item["price"]),
                is_available: Map.get(item, "available", true),
                store_images: item["storeImages"] || [],
                admin_note: item["adminNote"] || "",
                inserted_at: now,
                updated_at: now
              },
              on_conflict: {:replace, [
                :price,
                :is_available,
                :brand_aisle_id,
                :store_images,
                :admin_note,
                :updated_at
              ]},
              conflict_target: [:product_id, :brand_id]
            )
          end)

          count_acc + length(items)
        end)

      # {:ok, total_items}
      total_items
    end)
  end

  def import_products(%{"category" => _} = single_aisle, brand_id) do
    import_products(%{"aisles" => [single_aisle]}, brand_id)
  end

  @doc """
  Removes every product from a brand's store: its `brand_products` and `brand_aisles` rows,
  plus the master `products` rows no other brand uses. Then deletes the R2 images
  nothing else points at. Products shared with other brands are kept.
  """
  def delete_brand_products(brand_id) do
    result =
      Repo.transaction(fn ->
        links =
          from(bp in BrandProduct,
            where: bp.brand_id == ^brand_id,
            select: %{product_id: bp.product_id, store_images: bp.store_images}
          )
          |> Repo.all()

        product_ids = links |> Enum.map(& &1.product_id) |> Enum.uniq()

        {unlinked, _} = Repo.delete_all(from bp in BrandProduct, where: bp.brand_id == ^brand_id)
        Repo.delete_all(from a in BrandAisle, where: a.brand_id == ^brand_id)

        orphans =
          from(p in Product,
            where: p.id in ^product_ids,
            where: fragment("NOT EXISTS (SELECT 1 FROM brand_products bp WHERE bp.product_id = ?)", p.id),
            select: %{id: p.id, image_url: p.image_url, images: p.images}
          )
          |> Repo.all()

        {deleted, _} = Repo.delete_all(from p in Product, where: p.id in ^Enum.map(orphans, & &1.id))

        image_urls =
          Enum.flat_map(links, &image_list_urls(&1.store_images)) ++
            Enum.flat_map(orphans, &[&1.image_url | image_list_urls(&1.images)])

        %{products_unlinked: unlinked, products_deleted: deleted, image_urls: image_urls}
      end)

    with {:ok, %{image_urls: urls} = summary} <- result do
      images_deleted = delete_unused_images(urls)
      {:ok, summary |> Map.delete(:image_urls) |> Map.put(:images_deleted, images_deleted)}
    end
  end

  defp image_list_urls(images) do
    for %{"url" => url} <- images || [], do: url
  end

  @doc false
  # Deletes the R2 files behind `urls` that no product or store row still uses. Returns how many went.
  # Shared with Udo.Menus.
  def delete_unused_images(urls) do
    urls
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
    |> Enum.filter(&UploadImage.r2_url?/1)
    |> Enum.reject(&image_url_in_use?/1)
    |> Enum.count(fn url ->
      case UploadImage.delete_url(url) do
        :ok ->
          true

        {:error, reason} ->
          Logger.error("Could not delete #{url} from R2: #{inspect(reason)}")
          false
      end
    end)
  end

  defp image_url_in_use?(url) do
    Repo.exists?(
      from p in Product,
        where:
          p.image_url == ^url or
            fragment("EXISTS (SELECT 1 FROM unnest(?) AS i WHERE i->>'url' = ?)", p.images, ^url)
    ) or
      Repo.exists?(
        from bp in BrandProduct,
          where: fragment("EXISTS (SELECT 1 FROM unnest(?) AS i WHERE i->>'url' = ?)", bp.store_images, ^url)
      )
  end

  defp slugify(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s-]/, "")
    |> String.replace(~r/[\s-]+/, "_")
    |> String.trim("_")
  end

  defp parse_decimal(nil), do: nil
  defp parse_decimal(val) when is_number(val), do: Decimal.new("#{val}")
  defp parse_decimal(val) when is_binary(val) do
    case Decimal.parse(val) do
      {dec, _} -> dec
      :error -> nil
    end
  end

  # nil when the upload doesn't say, so re-imports keep a flag set by hand.
  defp sold_by_weight_flag(item) do
    case Map.get(item, "sold_by_weight", Map.get(item, "soldByWeight")) do
      v when v in [true, "true", 1, "1"] -> true
      v when v in [false, "false", 0, "0"] -> false
      _ -> nil
    end
  end

  defp warn_missing_weight_flag(product_id, item, nil) do
    uom = (item["unit_of_measure"] || item["uom"] || "") |> to_string() |> String.downcase() |> String.trim()

    if uom in ~w(lb lbs kg kgs) do
      Logger.warning("[Products] #{product_id} is sold per #{uom} but the upload has no sold_by_weight flag")
    end
  end

  defp warn_missing_weight_flag(_product_id, _item, _flag), do: :ok

  defp parse_integer(nil), do: nil
  defp parse_integer(val) when is_integer(val), do: val
  defp parse_integer(val) when is_binary(val) do
    case Integer.parse(val) do
      {int, _} -> int
      :error -> nil
    end
  end
  defp parse_integer(_), do: nil
end
