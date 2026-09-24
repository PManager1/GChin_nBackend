defmodule Udo.Repo.Migrations.AddLocationFieldsToAddresses do
  use Ecto.Migration

  def change do
    alter table(:addresses) do
      add :latitude, :float
      add :longitude, :float
      add :gate_code, :string
      add :label, :string
    end
  end
end
