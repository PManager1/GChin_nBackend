defmodule Udo.Repo.Migrations.CreateOrderTrackingGeologs do
  use Ecto.Migration

  # The shopper's path while an order is out for delivery (`Udo.Tracking`).
  # One row every ~20s, not every GPS fix.
  def change do
    create table(:order_tracking_geologs, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_id, references(:orders, on_delete: :delete_all, type: :binary_id), null: false
      # Deleting a worker keeps the delivery history.
      add :worker_id, references(:users, on_delete: :nilify_all, type: :binary_id)
      add :latitude, :float, null: false
      add :longitude, :float, null: false
      add :accuracy_m, :float
      add :heading, :float
      add :speed, :float
      # Server time; the phone's clock is kept only for reference.
      add :recorded_at, :utc_datetime_usec, null: false
      add :client_recorded_at, :utc_datetime_usec

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:order_tracking_geologs, [:order_id, :recorded_at])
    create index(:order_tracking_geologs, [:recorded_at])
  end
end
