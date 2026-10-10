defmodule Udo.Repo.Migrations.CreateOfferDeclines do
  use Ecto.Migration

  # A worker tapped ✕ on an offer (`Udo.Orders.decline_offer/2`). For 15 minutes that worker
  # gets no lobby offer and no push for the order. Going offline or an admin re-send deletes
  # the rows; the sweeper deletes rows older than a day.
  def change do
    create table(:offer_declines, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_id, references(:orders, on_delete: :delete_all, type: :binary_id), null: false
      add :worker_id, references(:users, on_delete: :delete_all, type: :binary_id), null: false
      add :declined_at, :utc_datetime, null: false
    end

    create unique_index(:offer_declines, [:order_id, :worker_id])
    create index(:offer_declines, [:worker_id])
  end
end
