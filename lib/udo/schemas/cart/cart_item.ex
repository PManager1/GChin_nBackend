defmodule Udo.Carts.CartItem do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "cart_items" do
    belongs_to :cart, Udo.Carts.Cart
    field :product_key, :string
    # Catalog product (products.id), when the item came from a store page.
    field :product_id, :string
    field :name, :string
    field :description, :string
    field :price, :decimal
    field :image_url, :string
    field :quantity, :integer, default: 0
    timestamps(type: :utc_datetime)
  end

  def changeset(item, attrs) do
    item
    |> cast(attrs, [:cart_id, :product_key, :product_id, :name, :description, :price, :image_url, :quantity])
    |> validate_required([:cart_id, :product_key])
    |> validate_number(:quantity, greater_than_or_equal_to: 0)
  end
end
