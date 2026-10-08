defmodule Udo.Tracking.Geolog do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "order_tracking_geologs" do
    field :latitude, :float
    field :longitude, :float
    field :accuracy_m, :float
    field :heading, :float
    field :speed, :float
    field :recorded_at, :utc_datetime_usec
    field :client_recorded_at, :utc_datetime_usec

    belongs_to :order, Udo.Orders.Order
    belongs_to :worker, Udo.Accounts.User, foreign_key: :worker_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(geolog, attrs) do
    geolog
    |> cast(attrs, [
      :order_id,
      :worker_id,
      :latitude,
      :longitude,
      :accuracy_m,
      :heading,
      :speed,
      :recorded_at,
      :client_recorded_at
    ])
    |> validate_required([:order_id, :latitude, :longitude, :recorded_at])
    |> validate_number(:latitude, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:longitude, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
  end
end
