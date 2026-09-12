defmodule Udo.Repo.Migrations.AddTagsToBrandProducts do
  use Ecto.Migration

  def change do
  alter table(:brand_products) do
    add :tags, {:array, :string}, default: []
  end
end
end
