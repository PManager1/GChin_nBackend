defmodule Udo.Brands.Brand do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, []}
  @derive {Jason.Encoder, only: [
    :id, :name, :brand_type, :logo_url, :banner_url, :is_active,
    :countries, :tags, :carousel_images, :accept_online_orders,
    :bot_ordering, :manual_location_count, :automation_status, :automation_notes
  ]}
  schema "brands" do
    field :name, :string
    field :brand_type, :string
    field :logo_url, :string
    field :banner_url, :string
    field :is_active, :boolean, default: true
    field :countries, {:array, :string}, default: []
    field :tags, {:array, :string}, default: []
    field :carousel_images, {:array, :string}, default: []
    field :accept_online_orders, :boolean, default: true
    field :bot_ordering, :boolean, default: false
    field :manual_location_count, :integer, default: 0
    field :automation_status, :string
    field :automation_notes, :string

    timestamps()
  end

  def changeset(brand, attrs) do
    brand
    |> cast(attrs, [
      :id, :name, :brand_type, :logo_url, :banner_url, :is_active,
      :countries, :tags, :carousel_images, :accept_online_orders,
      :bot_ordering, :manual_location_count, :automation_status, :automation_notes
    ])
    |> validate_required([:id, :name])
  end
end
