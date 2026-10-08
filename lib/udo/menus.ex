defmodule Udo.Menus do
  @moduledoc """
  Restaurant / local-business menus. Separate from the grocery import in `Udo.Products`:
  a menu upload always replaces the brand's whole menu, sections keep the file's order,
  and every product id is owned by one brand (`prod_<brandId>_<sectionSlug>_<nameSlug>`).
  """
  import Ecto.Query

  alias Udo.Repo
  alias Udo.Brands.{Brand, BrandAisle, BrandProduct}
  alias Udo.Products.Product

  @food_types ~w(restaurant localBusiness)
  @fallback_section "Menu"
  @compared_fields [:price, :description, :image, :modifier_data, :available]

  def food_brand_type?(type), do: type in @food_types

  @doc """
  Turns the uploaded `menu` list (`[%{"category" => ..., "items" => [...]}]`) into rows to insert.
  Pure: no DB access, so it can be tested on its own.

  Sections whose names slug the same are merged into the first one. When an item id repeats,
  the first copy is kept and every later copy gets a `duplicate` warning listing the fields
  where it differs (`differs: []` means an exact copy) and the values being dropped.
  """
  def build_menu(sections, brand_id) when is_list(sections) do
    state = %{aisles: %{}, aisle_order: [], kept: %{}, products: [], links: [], warnings: []}

    state =
      Enum.reduce(sections, state, fn section, state ->
        section = if is_map(section), do: section, else: %{}
        name = section_name(section["category"] || section["name"])
        slug = slugify(name) |> blank_to("menu")
        aisle_id = "aisle_#{brand_id}_#{slug}"

        state =
          cond do
            Map.has_key?(state.aisles, aisle_id) ->
              warn(state, %{type: "merged_section", section: name})

            true ->
              aisle = %{id: aisle_id, brand_id: brand_id, name: name, position: length(state.aisle_order), next_item: 0}
              %{state | aisles: Map.put(state.aisles, aisle_id, aisle), aisle_order: [aisle_id | state.aisle_order]}
          end

        aisle = state.aisles[aisle_id]

        Enum.reduce(List.wrap(section["items"]), state, fn item, state ->
          add_item(state, item, aisle, slug, brand_id)
        end)
      end)

    %{
      aisles:
        state.aisle_order
        |> Enum.reverse()
        |> Enum.map(&Map.delete(state.aisles[&1], :next_item)),
      products: Enum.reverse(state.products),
      links: Enum.reverse(state.links),
      warnings: Enum.reverse(state.warnings)
    }
  end

  defp add_item(state, item, aisle, section_slug, brand_id) do
    item = if is_map(item), do: item, else: %{}
    name = item["name"] |> to_string_or_empty() |> String.trim()
    name_slug = slugify(name)

    if name_slug == "" do
      warn(state, %{type: "no_name", section: aisle.name, name: name})
    else
      product_id = "prod_#{brand_id}_#{section_slug}_#{name_slug}"
      fields = item_fields(item)

      case state.kept do
        %{^product_id => kept} ->
          differs = Enum.filter(@compared_fields, &(kept[&1] != fields[&1]))

          warn(state, %{
            type: "duplicate",
            section: aisle.name,
            name: name,
            differs: Enum.map(differs, &Atom.to_string/1),
            dropped: Map.take(fields, differs)
          })

        _ ->
          aisle_id = aisle.id
          position = state.aisles[aisle_id].next_item

          product = %{
            id: product_id,
            name: name,
            description: fields.description,
            image_url: fields.image,
            modifier_data: fields.modifier_data,
            category_id: nil,
            tags: [],
            images: []
          }

          link = %{
            id: "#{brand_id}_#{product_id}",
            product_id: product_id,
            brand_id: brand_id,
            brand_aisle_id: aisle_id,
            price: to_decimal(fields.price),
            is_available: fields.available,
            position: position,
            store_images: [],
            admin_note: ""
          }

          %{
            state
            | kept: Map.put(state.kept, product_id, fields),
              aisles: update_in(state.aisles, [aisle_id, :next_item], &(&1 + 1)),
              products: [product | state.products],
              links: [link | state.links]
          }
      end
    end
  end

  defp item_fields(item) do
    %{
      price: to_number(item["price"]),
      description: item["description"] |> to_string_or_empty() |> String.trim(),
      image: item["raw_image_url"] || item["image_url"] || item["imageUrl"],
      modifier_data: modifier_data(item["modifier_data"]),
      available: item["available"] != false
    }
  end

  @doc """
  Replaces the brand's whole menu with the uploaded one in a single transaction.
  Old products no other store uses are deleted, then their unused R2 images.
  Refuses brands that aren't restaurants / local businesses.
  """
  def import_menu(brand_id, %{"menu" => sections}) when is_list(sections) do
    with {:ok, _brand} <- fetch_food_brand(brand_id),
         %{products: [_ | _]} = built <- build_menu(sections, brand_id) do
      result =
        Repo.transaction(fn ->
          now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
          stamp = &Map.merge(&1, %{inserted_at: now, updated_at: now})

          old =
            from(bp in BrandProduct,
              where: bp.brand_id == ^brand_id,
              select: %{product_id: bp.product_id, store_images: bp.store_images}
            )
            |> Repo.all()

          Repo.delete_all(from bp in BrandProduct, where: bp.brand_id == ^brand_id)
          Repo.delete_all(from a in BrandAisle, where: a.brand_id == ^brand_id)

          Repo.insert_all(BrandAisle, Enum.map(built.aisles, stamp))

          built.products
          |> Enum.map(stamp)
          |> Enum.chunk_every(500)
          |> Enum.each(
            &Repo.insert_all(Product, &1,
              on_conflict: {:replace_all_except, [:id, :inserted_at]},
              conflict_target: :id
            )
          )

          built.links
          |> Enum.map(stamp)
          |> Enum.chunk_every(500)
          |> Enum.each(&Repo.insert_all(BrandProduct, &1))

          new_ids = MapSet.new(built.products, & &1.id)
          stale_ids = old |> Enum.map(& &1.product_id) |> Enum.uniq() |> Enum.reject(&MapSet.member?(new_ids, &1))

          orphans =
            from(p in Product,
              where: p.id in ^stale_ids,
              where: fragment("NOT EXISTS (SELECT 1 FROM brand_products bp WHERE bp.product_id = ?)", p.id),
              select: %{id: p.id, image_url: p.image_url, images: p.images}
            )
            |> Repo.all()

          Repo.delete_all(from p in Product, where: p.id in ^Enum.map(orphans, & &1.id))

          Enum.flat_map(old, &image_list_urls(&1.store_images)) ++
            Enum.flat_map(orphans, &[&1.image_url | image_list_urls(&1.images)])
        end)

      with {:ok, image_urls} <- result do
        Udo.Products.delete_unused_images(image_urls)

        {:ok,
         %{
           sections: length(built.aisles),
           items: length(built.products),
           warnings: built.warnings
         }}
      end
    else
      %{products: []} -> {:error, :empty_menu}
      {:error, _} = error -> error
    end
  end

  def import_menu(_brand_id, _params), do: {:error, :missing_menu}

  @doc """
  The saved menu as `[%{category: section, items: [...]}]`, sections and items in upload order.
  Same item shape the store page's item cards use, plus `modifier_data`.
  Pass `all: true` to include unavailable items (admin view).
  """
  def list_menu(brand_id, opts \\ []) do
    query =
      from(bp in BrandProduct,
        join: p in Product,
        on: p.id == bp.product_id,
        left_join: ba in BrandAisle,
        on: ba.id == bp.brand_aisle_id,
        where: bp.brand_id == ^brand_id,
        where: is_nil(p.discontinued_at),
        order_by: [asc_nulls_last: ba.position, asc: ba.name, asc_nulls_last: bp.position, asc: p.name],
        select: %{
          section: ba.name,
          product_id: p.id,
          name: p.name,
          description: p.description,
          price: bp.price,
          image_url: p.image_url,
          modifier_data: p.modifier_data,
          available: bp.is_available
        }
      )

    query = if opts[:all], do: query, else: where(query, [bp], bp.is_available == true)

    query
    |> Repo.all()
    |> Enum.map(fn item ->
      %{item | price: item.price && Decimal.to_float(item.price), image_url: item.image_url || ""}
    end)
    |> Enum.chunk_by(& &1.section)
    |> Enum.map(fn [first | _] = items ->
      %{category: first.section || @fallback_section, items: Enum.map(items, &Map.delete(&1, :section))}
    end)
  end

  defp fetch_food_brand(brand_id) do
    case Repo.get(Brand, brand_id) do
      nil -> {:error, :brand_not_found}
      %Brand{brand_type: type} = brand -> if food_brand_type?(type), do: {:ok, brand}, else: {:error, :not_a_food_store}
    end
  end

  defp warn(state, warning), do: %{state | warnings: [warning | state.warnings]}

  defp section_name(value) do
    value |> to_string_or_empty() |> String.trim() |> blank_to(@fallback_section)
  end

  defp blank_to("", fallback), do: fallback
  defp blank_to(value, _fallback), do: value

  defp to_string_or_empty(nil), do: ""
  defp to_string_or_empty(value) when is_binary(value), do: value
  defp to_string_or_empty(value), do: to_string(value)

  defp to_number(n) when is_number(n), do: n

  defp to_number(s) when is_binary(s) do
    case Float.parse(String.trim(s)) do
      {f, _} -> f
      :error -> nil
    end
  end

  defp to_number(_), do: nil

  defp to_decimal(nil), do: nil
  defp to_decimal(n), do: Decimal.new("#{n}")

  # The column is jsonb; a bare list of groups is wrapped so it is stored like the scraper's shape.
  defp modifier_data(%{} = data) when map_size(data) > 0, do: data
  defp modifier_data([_ | _] = groups), do: %{"groups" => groups}
  defp modifier_data(_), do: nil

  defp image_list_urls(images) do
    for %{"url" => url} <- images || [], do: url
  end

  # Same rule as the grocery import (Udo.Products), so ids line up with what admins expect.
  defp slugify(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s-]/, "")
    |> String.replace(~r/[\s-]+/, "_")
    |> String.trim("_")
  end
end
