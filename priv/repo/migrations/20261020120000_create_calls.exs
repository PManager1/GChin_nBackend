defmodule Udo.Repo.Migrations.CreateCalls do
  use Ecto.Migration

  # Restaurant call log for /a/calls (Udo.Calls). One row per restaurant, not per dial:
  # each call updates the row and adds to `comments` ([{at, by, by_name, text}], newest first).
  # The status and tag lists live in Udo.Call, so adding one needs no migration.
  # Prod: run the same SQL in the Supabase SQL editor BEFORE deploying (deploy doesn't migrate).
  def change do
    create table(:calls, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :restaurant_name, :string, null: false
      add :contact_name, :string
      # Digits only, e.g. 2025550147
      add :phone, :string
      add :city, :string
      add :state, :string, size: 2
      add :zip, :string
      add :status, :string, null: false, default: "new"
      add :priority, :string, null: false, default: "medium"
      add :tags, {:array, :string}, null: false, default: []
      add :follow_up_at, :utc_datetime_usec
      add :last_called_at, :utc_datetime_usec
      add :call_count, :integer, null: false, default: 0
      # One jsonb list (like orders.final_adjustments), not a jsonb[] array.
      add :comments, :jsonb, null: false, default: "[]"
      # Brands use 24-char text ids (Udo.Brands.Brand.new_id/0); leads use UUIDs.
      add :brand_id, references(:brands, type: :string, on_delete: :nilify_all)
      add :lead_id, references(:leads, type: :binary_id, on_delete: :nilify_all)
      add :deleted_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:calls, :calls_priority, check: "priority IN ('high','medium','low')")

    create constraint(:calls, :calls_follow_up_needs_date,
             check: "status <> 'follow_up' OR follow_up_at IS NOT NULL"
           )

    create index(:calls, [:status])
    create index(:calls, [:last_called_at])
    create index(:calls, [:follow_up_at])
    create index(:calls, [:phone])
    create index(:calls, [:brand_id])
    create index(:calls, [:lead_id])
    create index(:calls, [:deleted_at])
  end
end
