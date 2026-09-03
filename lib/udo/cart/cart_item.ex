defmodule Udo.CartItem do
  @moduledoc """
  Ecto schema for the `pro_carts` table.

  Represents a cart item persisted to the database, keyed by (user_id, store_id, product_id).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  @foreign_key_type :binary_id

  schema "carts" do
    field :user_id, :string
    field :store_id, :string
    field :product_id, :string
    field :name, :string
    field :price, :float
    field :quantity, :integer, default: 1
    field :image, :string
    field :note, :string, default: ""
    field :replacements, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  @doc """
  Builds a cart item changeset.
  """
  def changeset(cart_item, params) do
    cart_item
    |> cast(params, [
      :user_id,
      :store_id,
      :product_id,
      :name,
      :price,
      :quantity,
      :image,
      :note,
      :replacements
    ])
    |> validate_required([:user_id, :store_id, :product_id, :name, :price, :quantity])
  end
end
