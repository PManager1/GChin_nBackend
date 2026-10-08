defmodule Udo.Brands.BrandAisle do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  @foreign_key_type :string

  schema "brand_aisles" do
    field :name, :string
    field :brand_id, :string
    field :category_id, :string
    field :position, :integer

    timestamps()
  end
end
