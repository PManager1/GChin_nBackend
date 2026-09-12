defmodule Udo.Brands.BrandProduct do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  @foreign_key_type :string

  schema "brand_products" do
    field :product_id, :string
    field :brand_id, :string
    field :brand_aisle_id, :string
    field :price, :decimal
    field :is_available, :boolean, default: true

    timestamps()
  end

  def changeset(brand_product, attrs) do
    brand_product
    |> cast(attrs, [:id, :product_id, :brand_id, :brand_aisle_id, :price, :is_available])
    |> validate_required([:id, :product_id, :brand_id, :price])
  end
end
