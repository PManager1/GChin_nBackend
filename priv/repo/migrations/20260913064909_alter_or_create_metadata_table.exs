defmodule Udo.Repo.Migrations.AlterOrCreateMetadataTable do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:metadata, primary_key: false) do
      add :id, :string, primary_key: true
      add :type, :string, null: false
      add :data, :jsonb, default: "{}"

      timestamps(type: :utc_datetime)
    end
  end
end
