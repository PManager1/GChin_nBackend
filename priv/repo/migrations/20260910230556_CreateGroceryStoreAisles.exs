defmodule Udo.Repo.Migrations.CreateGroceryStoreAisles do
  use Ecto.Migration

  def change do
    create table(:grocery_store_aisles) do
      add :brand_id, :string, null: false
      add :store, :jsonb
      add :aisles, :jsonb, default: "[]", null: false

      timestamps()
    end

    create unique_index(:grocery_store_aisles, [:brand_id])
  end
end
