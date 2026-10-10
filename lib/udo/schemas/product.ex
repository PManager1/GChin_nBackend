defmodule Udo.Products.Product do
  use Ecto.Schema
  # FIX (warning): unused import, delete it.
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  @foreign_key_type :string

  schema "products" do
    field :name, :string
    field :description, :string
    field :image_url, :string
    field :upc_barcode, :string
    field :brand_name, :string
    field :category_id, :string
    field :pack_count, :integer
    field :unit_size, :decimal
    field :unit_of_measure, :string
    # Loose-weight item (priced per lb/kg): the shopper enters a weight when picking.
    field :sold_by_weight, :boolean, default: false
    field :discontinued_at, :naive_datetime
    field :tags, {:array, :string}, default: []
    field :images, {:array, :map}, default: []
    field :modifier_data, :map

    has_many :brand_products, Udo.Brands.BrandProduct, foreign_key: :product_id

    timestamps()
  end
end
