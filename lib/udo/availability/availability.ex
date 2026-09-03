defmodule Udo.Availability do
  @moduledoc """
  Ecto schema for the pro_availabilities table.

  Represents a user's available delivery time slots with capacity limits.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  @foreign_key_type :binary_id

  schema "pro_availabilities" do
    field :user_id, :string
    field :date, :date
    field :slot_id, :string
    field :start_time, :string
    field :end_time, :string
    field :max_capacity, :integer, default: 1

    timestamps(type: :utc_datetime)
  end

  @doc """
  Builds an availability changeset.
  """
  def changeset(availability, params) do
    availability
    |> cast(params, [:user_id, :date, :slot_id, :start_time, :end_time, :max_capacity])
    |> validate_required([:user_id, :date, :slot_id, :start_time, :end_time, :max_capacity])
    |> validate_number(:max_capacity, greater_than: 0)
  end
end
