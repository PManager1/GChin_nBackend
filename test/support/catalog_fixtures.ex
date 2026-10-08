defmodule Udo.CatalogFixtures do
  @moduledoc "Stores with a location and products on their shelves, for reorder tests."

  alias Udo.Brands.{Brand, BrandLocation, BrandProduct}
  alias Udo.Products.Product
  alias Udo.Repo

  @doc "An active grocery store with one active location."
  def store!(attrs \\ %{}) do
    brand =
      %Brand{}
      |> Brand.changeset(Map.merge(%{id: Brand.new_id(), name: "Fresh Mart", brand_type: "grocery"}, attrs))
      |> Repo.insert!()

    %BrandLocation{}
    |> BrandLocation.changeset(%{id: Brand.new_id(), brand_id: brand.id, name: "Main", address: "1 Main St"})
    |> Repo.insert!()

    brand
  end

  @doc "A catalog product on `brand`'s shelf at `price`. Returns `%{product, shelf}`."
  def product!(brand, name, price, opts \\ []) do
    product =
      Repo.insert!(%Product{
        id: Brand.new_id(),
        name: name,
        description: Keyword.get(opts, :description, ""),
        image_url: "https://img.test/#{name}.png",
        discontinued_at: Keyword.get(opts, :discontinued_at)
      })

    shelf =
      Repo.insert!(%BrandProduct{
        id: Brand.new_id(),
        product_id: product.id,
        brand_id: brand.id,
        price: Decimal.new(price),
        is_available: Keyword.get(opts, :available, true)
      })

    %{product: product, shelf: shelf}
  end
end
