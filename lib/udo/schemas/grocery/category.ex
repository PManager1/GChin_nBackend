defmodule Udo.Products.Category do
  use Ecto.Schema

  @primary_key {:id, :string, []}
  @foreign_key_type :string

  schema "categories" do
    field :name, :string
    field :parent_id, :string

    timestamps()
  end
end
