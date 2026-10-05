defmodule Udo.Repo.Migrations.CreateGroceryStoreAisles do
  use Ecto.Migration

  def change do
    # Was 20260910230556, the same version as add_brand_fields_to_orders, which blocked
    # `mix ecto.migrate`. Renumbered; if_not_exists keeps it safe to re-run.
    create_if_not_exists table(:grocery_store_aisles) do
      add :brand_id, :string, null: false
      add :store, :jsonb
      add :aisles, :jsonb, default: "[]", null: false

      timestamps()
    end

    create_if_not_exists unique_index(:grocery_store_aisles, [:brand_id])
  end
end
