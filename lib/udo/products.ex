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
      select: %{
        # category: p.category_id,
        category: coalesce(c.name, p.category_id),
        name: p.name,
        description: p.description,
        price: bp.price,
        image_url: p.image_url
      }
    )
    |> Repo.all()
    |> Enum.map(fn item ->
      %{item | price: item.price && Decimal.to_float(item.price)}
    end)
    |> Enum.group_by(& &1.category)
    |> Enum.map(fn {category, items} ->
      %{category: category || "Other", items: Enum.map(items, &Map.delete(&1, :category))}
    end)
  end



  @doc """
  Fetches all products for a specific brand alongside master details, aisle name, and custom fields.
  """
  def list_brand_products(brand_id) do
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
    |> Repo.all()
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

def update_brand_product(brand_id, product_id, params) do
    bp = Repo.get_by(BrandProduct, brand_id: brand_id, product_id: product_id)
    p = Repo.get(Product, product_id)

    cond do
      is_nil(p) ->
        {:error, "Product #{product_id} not found"}

      is_nil(bp) ->
        {:error, "BrandProduct for brand #{brand_id} not found"}

      true ->
        Repo.transaction(fn ->
          # Update product name & details if present
          if params["name"] do
            p |> Ecto.Changeset.change(%{name: params["name"]}) |> Repo.update!()
          end

          # Update brand_product inventory details
          if params["price"] do
            bp |> Ecto.Changeset.change(%{price: parse_decimal(params["price"])}) |> Repo.update!()
          end
        end)
    end
  end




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
  |> select([bp, p], %{name: p.name, description: p.description, price: bp.price, image_url: p.image_url})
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
              %BrandAisle{id: aisle_id, brand_id: brand_id, name: category_name},
              on_conflict: {:replace, [:name, :updated_at]},
              conflict_target: :id
            )

          # 2. Upsert master products and retailer inventory links
          Enum.each(items, fn item ->
            product_id = "prod_" <> slugify(item["name"])
            image_url = item["raw_image_url"] || item["image_url"] || item["imageUrl"]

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
              ]},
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
