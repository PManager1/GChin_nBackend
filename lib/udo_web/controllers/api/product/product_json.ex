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
      images: with_current_image(product.images || [], product.image_url),
      storeImages: product.store_images || [],
      adminNote: product.admin_note || ""
    }
  end

  # Most imported products have their scraped image only in image_url (images is empty).
  # Show it as gallery #1 so editors see it, and a gallery save never drops it by omission.
  # (Display only; Udo.Products adds it to the stored list on the first gallery change.)
  defp with_current_image(images, url) when is_binary(url) and url != "" do
    if Enum.any?(images, &(is_map(&1) and (&1["url"] || &1[:url]) == url)) do
      images
    else
      [%{"url" => url, "source" => "imported", "hidden" => false, "isPrimary" => true, "size" => "original", "version" => ""} | images]
    end
  end

  defp with_current_image(images, _url), do: images

  defp parse_price(%Decimal{} = price), do: Decimal.to_float(price)
  defp parse_price(price) when is_number(price), do: price
  defp parse_price(_), do: 0.0
end
