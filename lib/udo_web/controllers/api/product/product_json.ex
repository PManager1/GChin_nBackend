defmodule UdoWeb.Admin.ProductJSON do
  @doc """
  Renders products in the nested aisles structure expected by SvelteKit.
  """
  def index(%{products: products} = assigns) do
    brand_id = Map.get(assigns, :brand_id, "")

    aisles =
      products
      |> Enum.group_by(fn p -> p.aisle_name || "Uncategorized" end)
      |> Enum.map(fn {category, items} ->
        %{
          category: category,
          items: Enum.map(items, &item/1)
        }
      end)

    %{
      brandId: brand_id,
      store: nil,
      aisles: aisles
    }
  end

  @doc "One store item (also used by the create/update/image endpoints)."
  def item(product) do
    %{
      id: product.id,
      name: product.name,
      description: product.description || "",
      raw_image_url: product.image_url || "",
      price: parse_price(product.price),
      available: if(is_nil(product.is_available), do: true, else: product.is_available),
      category: product.aisle_name || "",
      tags: product.tags || [],
      images: product.images || [],
      storeImages: product.store_images || [],
      adminNote: product.admin_note || ""
    }
  end

  defp parse_price(%Decimal{} = price), do: Decimal.to_float(price)
  defp parse_price(price) when is_number(price), do: price
  defp parse_price(_), do: 0.0
end
