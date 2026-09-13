defmodule Udo.Brands.BrandLocation do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  @derive {Jason.Encoder, only: [
    :id,
    :brand_id,
    :brand_type,
    :store_number,
    :name,
    :address,
    :city,
    :state,
    :zip_code,
    :country,
    :latitude,
    :longitude,
    :hours,
    :delivery_radius,
    :delivery_enabled,
    :pickup_enabled,
    :is_active,
    :inserted_at,
    :updated_at
  ]}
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

  @doc false
  def changeset(brand_location, attrs) do
    brand_location
    |> cast(attrs, [
      :id,
      :brand_id,
      :brand_type,
      :store_number,
      :name,
      :address,
      :city,
      :state,
      :zip_code,
      :country,
      :latitude,
      :longitude,
      :hours,
      :delivery_radius,
      :delivery_enabled,
      :pickup_enabled,
      :is_active
    ])
    |> validate_required([:brand_id, :name, :address])
  end
end
