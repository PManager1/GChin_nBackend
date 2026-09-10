defmodule Udo.Repo.Migrations.CreateOrdersTable do
  use Ecto.Migration

  def change do
    create table(:orders, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_number, :string, null: false

      # Foreign keys & Store identifiers
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all), null: false
      add :brand_id, :string, null: false

      # Lifecycle & Payment states
      add :status, :string, null: false, default: "pending"
      add :payment_status, :string, null: false, default: "unpaid"

      # Explicit Financial Breakdown
      add :subtotal, :decimal, precision: 10, scale: 2, null: false, default: "0.00"
      add :delivery_fee, :decimal, precision: 10, scale: 2, null: false, default: "0.00"
      add :service_fee, :decimal, precision: 10, scale: 2, null: false, default: "0.00"
      add :tax, :decimal, precision: 10, scale: 2, null: false, default: "0.00"
      add :tip, :decimal, precision: 10, scale: 2, null: false, default: "0.00"
      add :total_amount, :decimal, precision: 10, scale: 2, null: false, default: "0.00"

      # Order Snapshots & Details
      add :item_count, :integer, null: false, default: 0
      add :delivery_address, :map, null: false, default: "{}"
      add :items_snapshot, :map, null: false, default: "[]"
      add :delivery_notes, :text

      timestamps()
    end

    create unique_index(:orders, [:order_number])
    create index(:orders, [:user_id])
    create index(:orders, [:brand_id])
    create index(:orders, [:status])
  end
end
