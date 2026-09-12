defmodule Udo.Repo.Migrations.AddCatalogFields do
  use Ecto.Migration

  def change do
    alter table(:products) do
      add :tags, {:array, :string}, default: []
      add :images, {:array, :map}, default: []
    end

    alter table(:brand_products) do
      add :store_images, {:array, :map}, default: []
      add :admin_note, :text
    end
  end
end
