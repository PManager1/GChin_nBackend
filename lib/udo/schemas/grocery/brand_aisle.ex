defmodule Udo.Grocery.BrandAisle do
  use Ecto.Schema
  import Ecto.Changeset

  schema "brand_aisles" do
    field :brand_id, :string
    field :store, :map
    field :aisles, {:array, :map}

    timestamps()
  end

  def changeset(brand_aisle, attrs) do
    brand_aisle
    |> cast(attrs, [:brand_id, :store, :aisles])
    |> validate_required([:brand_id, :aisles])
  end
end
