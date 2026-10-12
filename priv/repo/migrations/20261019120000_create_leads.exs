defmodule Udo.Repo.Migrations.CreateLeads do
  use Ecto.Migration

  # One table for every lead source (Talk to Jay now; ads, forms, webhooks later).
  # Real columns for what every lead has; anything source-specific goes in `data`.
  # Prod: run the same SQL in the Supabase SQL editor BEFORE deploying (deploy doesn't migrate).
  def change do
    create table(:leads, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :source, :string, size: 30, null: false
      add :kind, :string, size: 20, null: false
      add :name, :string, size: 60, null: false
      # Digits only, e.g. 2025550147
      add :phone, :string, size: 10
      add :email, :string, size: 160
      add :status, :string, size: 10, null: false, default: "open"
      add :checked_at, :utc_datetime_usec
      add :checked_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :data, :map, null: false, default: %{}

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:leads, :leads_kind,
             check: "kind IN ('restaurant','driver','customer','other')"
           )

    create constraint(:leads, :leads_status, check: "status IN ('open','done')")

    create index(:leads, [:status, :inserted_at])
    create index(:leads, [:phone])
    create index(:leads, [:source])
    create index(:leads, [:kind])
  end
end
