defmodule Udo.Address do
  @moduledoc """
  Ecto schema for user delivery addresses.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @valid_address_types ~w(house apartment office hotel other)
  @valid_delivery_preferences ~w(leave_at_door hand_to_me meet_at_location)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "addresses" do
    field :user_id, :binary_id
    field :display, :string
    field :address_type, :string
    field :unit_number, :string
    field :instructions, :string
    field :delivery_preference, :string
    field :is_gifting, :boolean, default: false
    field :is_default, :boolean, default: true
    field :latitude, :float
    field :longitude, :float
    field :gate_code, :string
    field :label, :string

    timestamps()
  end

  @type t :: %__MODULE__{}

  @required_fields ~w(user_id display address_type)a
  @optional_fields ~w(unit_number instructions delivery_preference is_gifting is_default
                      latitude longitude gate_code label)a

  @doc "Builds a changeset for an address record."
  def changeset(address, attrs) do
    address
    |> cast(normalize_attrs(attrs), @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_inclusion(:address_type, @valid_address_types)
    |> validate_inclusion(:delivery_preference, @valid_delivery_preferences, allow_nil: true)
    |> validate_number(:latitude, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:longitude, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
    |> foreign_key_constraint(:user_id)
  end

  defp normalize_attrs(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end
end
