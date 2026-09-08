defmodule Udo.Carts.Cart do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "carts" do
    field :user_id, :binary_id
    field :brand_id, :string
    field :brand_name, :string
    field :brand_logo_url, :string
    has_many :items, Udo.Carts.CartItem
    timestamps(type: :utc_datetime)
  end

  def changeset(cart, attrs) do
    cart
    |> cast(attrs, [:user_id, :brand_id, :brand_name, :brand_logo_url])
    |> validate_required([:user_id, :brand_id])
  end
end
