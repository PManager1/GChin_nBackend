defmodule Udo.Brands.Brand do
  use Ecto.Schema
  import Ecto.Changeset

  @brand_types ~w(restaurant grocery convenience pharmacy retail localBusiness)

  # Maps the camelCase keys the Svelte admin (and the old Go API) use
  # to this schema's snake_case fields.
  @api_to_field %{
    "name" => "name",
    "brandType" => "brand_type",
    "logoUrl" => "logo_url",
    "bannerUrl" => "banner_url",
    "isActive" => "is_active",
    "countries" => "countries",
    "tags" => "tags",
    "carouselImages" => "carousel_images",
    "imageTags" => "image_tags",
    "acceptOnlineOrders" => "accept_online_orders",
    "botOrdering" => "bot_ordering",
    "manualLocationCount" => "manual_location_count",
    "automationStatus" => "automation_status",
    "automationNotes" => "automation_notes",
    "searchAliases" => "search_aliases"
  }

  @updatable_fields [
    :name, :brand_type, :logo_url, :banner_url, :is_active,
    :countries, :tags, :carousel_images, :image_tags, :accept_online_orders,
    :bot_ordering, :manual_location_count, :automation_status, :automation_notes,
    :search_aliases
  ]

  @primary_key {:id, :string, []}
  schema "brands" do
    field :name, :string
    field :brand_type, :string
    field :logo_url, :string
    field :banner_url, :string
    field :is_active, :boolean, default: true
    field :countries, {:array, :string}, default: []
    field :tags, {:array, :string}, default: []
    field :carousel_images, {:array, :string}, default: []
    field :image_tags, :map, default: %{}
    field :accept_online_orders, :boolean, default: true
    field :bot_ordering, :boolean, default: false
    field :manual_location_count, :integer, default: 0
    field :automation_status, :string
    field :automation_notes, :string
    field :search_aliases, {:array, :string}, default: []

    # Restaurant owner (Udo.Brands.create_owner_brand/3) and Jay's approval. Not in the admin
    # API fields: only Udo.Brands sets these.
    field :owner_user_id, :binary_id
    field :owner_approved_at, :utc_datetime

    timestamps()
  end

  # Used for creating brands (id is set explicitly, see new_id/0).
  def changeset(brand, attrs) do
    brand
    |> cast(attrs, [:id | @updatable_fields])
    |> update_change(:name, &String.trim/1)
    |> update_change(:tags, &normalize_tags/1)
    |> validate_required([:id, :name, :brand_type])
    |> validate_inclusion(:brand_type, @brand_types)
    |> unique_constraint(:id, name: :brands_pkey)
  end

  # Used for updates: never lets the client change the primary key.
  def update_changeset(brand, attrs) do
    brand
    |> cast(attrs, @updatable_fields)
    |> update_change(:name, &String.trim/1)
    |> update_change(:tags, &normalize_tags/1)
    |> validate_required([:name])
    |> validate_inclusion(:brand_type, @brand_types)
  end

  @doc """
  Generates a 24-char hex id in the same format as the Mongo ObjectIds the
  existing brands were migrated with (4-byte timestamp + 8 random bytes).
  """
  def new_id do
    (<<System.system_time(:second)::32>> <> :crypto.strong_rand_bytes(8))
    |> Base.encode16(case: :lower)
  end

  # Same rule as Go: lowercase, trimmed, spaces become underscores.
  defp normalize_tags(nil), do: nil
  defp normalize_tags(tags) do
    tags
    |> Enum.map(&(&1 |> String.trim() |> String.replace(" ", "_") |> String.downcase()))
    |> Enum.reject(&(&1 == ""))
  end

  @doc "The brand as a camelCase map, matching what the Go API returned."
  def to_api(b) do
    %{
      id: b.id,
      name: b.name,
      brandType: b.brand_type,
      logoUrl: b.logo_url,
      bannerUrl: b.banner_url,
      isActive: b.is_active,
      countries: b.countries,
      tags: b.tags,
      carouselImages: b.carousel_images,
      imageTags: b.image_tags || %{},
      acceptOnlineOrders: b.accept_online_orders,
      botOrdering: b.bot_ordering,
      manualLocationCount: b.manual_location_count,
      automationStatus: b.automation_status,
      automationNotes: b.automation_notes,
      searchAliases: b.search_aliases || [],
      createdAt: b.inserted_at,
      updatedAt: b.updated_at
    }
  end

  @doc "Converts a camelCase API payload into snake_case attrs for the changeset. Unknown keys are dropped."
  def from_api(params) when is_map(params) do
    for {api_key, field} <- @api_to_field, Map.has_key?(params, api_key), into: %{} do
      {field, params[api_key]}
    end
  end
end

# JSON output in camelCase, matching what the Go API returned and what the
# Svelte admin reads (brand.brandType, brand.isActive, brand.logoUrl, ...).
defimpl Jason.Encoder, for: Udo.Brands.Brand do
  def encode(brand, opts), do: brand |> Udo.Brands.Brand.to_api() |> Jason.Encode.map(opts)
end





# defmodule Udo.Brands.Brand do
#   use Ecto.Schema
#   import Ecto.Changeset

#   @brand_types ~w(restaurant grocery convenience pharmacy retail localBusiness)

#   # Maps the camelCase keys the Svelte admin (and the old Go API) use
#   # to this schema's snake_case fields.
#   @api_to_field %{
#     "name" => "name",
#     "brandType" => "brand_type",
#     "logoUrl" => "logo_url",
#     "bannerUrl" => "banner_url",
#     "isActive" => "is_active",
#     "countries" => "countries",
#     "tags" => "tags",
#     "carouselImages" => "carousel_images",
#     "acceptOnlineOrders" => "accept_online_orders",
#     "botOrdering" => "bot_ordering",
#     "manualLocationCount" => "manual_location_count",
#     "automationStatus" => "automation_status",
#     "automationNotes" => "automation_notes"
#   }

#   @updatable_fields [
#     :name, :brand_type, :logo_url, :banner_url, :is_active,
#     :countries, :tags, :carousel_images, :accept_online_orders,
#     :bot_ordering, :manual_location_count, :automation_status, :automation_notes
#   ]

#   @primary_key {:id, :string, []}
#   schema "brands" do
#     field :name, :string
#     field :brand_type, :string
#     field :logo_url, :string
#     field :banner_url, :string
#     field :is_active, :boolean, default: true
#     field :countries, {:array, :string}, default: []
#     field :tags, {:array, :string}, default: []
#     field :carousel_images, {:array, :string}, default: []
#     field :accept_online_orders, :boolean, default: true
#     field :bot_ordering, :boolean, default: false
#     field :manual_location_count, :integer, default: 0
#     field :automation_status, :string
#     field :automation_notes, :string

#     timestamps()
#   end

#   # Used for creating brands (id is set explicitly).
#   def changeset(brand, attrs) do
#     brand
#     |> cast(attrs, [:id | @updatable_fields])
#     |> validate_required([:id, :name])
#     |> validate_inclusion(:brand_type, @brand_types)
#   end

#   # Used for updates: never lets the client change the primary key.
#   def update_changeset(brand, attrs) do
#     brand
#     |> cast(attrs, @updatable_fields)
#     |> update_change(:name, &String.trim/1)
#     |> validate_required([:name])
#     |> validate_inclusion(:brand_type, @brand_types)
#   end

#   @doc "Converts a camelCase API payload into snake_case attrs for the changeset. Unknown keys are dropped."
#   def from_api(params) when is_map(params) do
#     for {api_key, field} <- @api_to_field, Map.has_key?(params, api_key), into: %{} do
#       {field, params[api_key]}
#     end
#   end
# end

# # JSON output in camelCase, matching what the Go API returned and what the
# # Svelte admin reads (brand.brandType, brand.isActive, brand.logoUrl, ...).
# defimpl Jason.Encoder, for: Udo.Brands.Brand do
#   def encode(b, opts) do
#     %{
#       id: b.id,
#       name: b.name,
#       brandType: b.brand_type,
#       logoUrl: b.logo_url,
#       bannerUrl: b.banner_url,
#       isActive: b.is_active,
#       countries: b.countries,
#       tags: b.tags,
#       carouselImages: b.carousel_images,
#       acceptOnlineOrders: b.accept_online_orders,
#       botOrdering: b.bot_ordering,
#       manualLocationCount: b.manual_location_count,
#       automationStatus: b.automation_status,
#       automationNotes: b.automation_notes,
#       createdAt: b.inserted_at,
#       updatedAt: b.updated_at
#     }
#     |> Jason.Encode.map(opts)
#   end
# end






# defmodule Udo.Brands.Brand do
#   use Ecto.Schema
#   import Ecto.Changeset

#   @primary_key {:id, :string, []}
#   @derive {Jason.Encoder, only: [
#     :id, :name, :brand_type, :logo_url, :banner_url, :is_active,
#     :countries, :tags, :carousel_images, :accept_online_orders,
#     :bot_ordering, :manual_location_count, :automation_status, :automation_notes
#   ]}
#   schema "brands" do
#     field :name, :string
#     field :brand_type, :string
#     field :logo_url, :string
#     field :banner_url, :string
#     field :is_active, :boolean, default: true
#     field :countries, {:array, :string}, default: []
#     field :tags, {:array, :string}, default: []
#     field :carousel_images, {:array, :string}, default: []
#     field :accept_online_orders, :boolean, default: true
#     field :bot_ordering, :boolean, default: false
#     field :manual_location_count, :integer, default: 0
#     field :automation_status, :string
#     field :automation_notes, :string

#     timestamps()
#   end

#   def changeset(brand, attrs) do
#     brand
#     |> cast(attrs, [
#       :id, :name, :brand_type, :logo_url, :banner_url, :is_active,
#       :countries, :tags, :carousel_images, :accept_online_orders,
#       :bot_ordering, :manual_location_count, :automation_status, :automation_notes
#     ])
#     |> validate_required([:id, :name])
#   end
# end
