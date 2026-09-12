defmodule Udo.Repo.Migrations.CreateBrandAisles do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:brand_aisles) do
      add :brand_id, :string, null: false
      add :store, :jsonb
      add :aisles, :jsonb, default: "[]", null: false

      timestamps()
    end

    create_if_not_exists unique_index(:brand_aisles, [:brand_id])
  end
end
