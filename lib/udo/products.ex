defmodule Udo.Products do
  import Ecto.Query

  alias Udo.Repo
  alias Udo.Products.Product
  alias Udo.Brands.{BrandAisle, BrandProduct}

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

  @doc """
  Imports uploaded product JSON array into `products`, `brand_aisles`, and `brand_products` tables.
  """
  def import_products(%{"aisles" => aisles}, brand_id) when is_list(aisles) do
    Repo.transaction(fn ->
      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      total_items =
        Enum.reduce(aisles, 0, fn aisle_data, count_acc ->
          category_name = aisle_data["category"] || aisle_data["name"] || "General"
          items = aisle_data["items"] || []
          aisle_id = "aisle_#{brand_id}_#{slugify(category_name)}"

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
                category_id: item["category_id"],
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

      {:ok, total_items}
    end)
  end

  def import_products(%{"category" => _} = single_aisle, brand_id) do
    import_products(%{"aisles" => [single_aisle]}, brand_id)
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
