defmodule Udo.Brands.BrandLocation do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  schema "brand_locations" do
    field :brand_id, :string
    field :brand_type, :string
    field :store_number, :string
    field :name, :string
    field :address, :string
    field :city, :string
    field :state, :string
    field :zip_code, :string
    field :country, :string
    field :latitude, :float
    field :longitude, :float
    field :hours, :map
    field :delivery_radius, :float
    field :delivery_enabled, :boolean, default: true
    field :pickup_enabled, :boolean, default: true
    field :is_active, :boolean, default: true

    timestamps(type: :utc_datetime)
  end
end
