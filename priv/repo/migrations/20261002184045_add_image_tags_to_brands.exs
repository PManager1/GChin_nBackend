defmodule Udo.Repo.Migrations.AddImageTagsToBrands do
  use Ecto.Migration

  # Per-image tags for the carousel: %{"<image url>" => ["tag", ...]}
  def change do
    alter table(:brands) do
      add :image_tags, :map, default: %{}
    end
  end
end
