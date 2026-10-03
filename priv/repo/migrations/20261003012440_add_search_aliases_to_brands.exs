defmodule Udo.Repo.Migrations.AddSearchAliasesToBrands do
  use Ecto.Migration

  # Alternate spellings the brand search should match, e.g. "HEB" / "H-E-B" for "H.E.B".
  def change do
    alter table(:brands) do
      add :search_aliases, {:array, :string}, default: [], null: false
    end
  end
end
