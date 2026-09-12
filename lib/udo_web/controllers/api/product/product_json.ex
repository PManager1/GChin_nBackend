defmodule UdoWeb.Admin.ProductJSON do
  @doc """
  Renders a list of brand products.
  """
  def index(%{products: products}) do
    %{
      success: true,
      data: for(product <- products, do: data(product))
    }
  end

  defp data(product) do
    %{
      id: product.id,
      name: product.name,
      description: product.description,
      image_url: product.image_url,
      price: parse_price(product.price),
      is_available: product.is_available,
      aisle_name: product.aisle_name
    }
  end

  defp parse_price(%Decimal{} = price), do: Decimal.to_float(price)
  defp parse_price(price) when is_number(price), do: price
  defp parse_price(_), do: 0.0
end
