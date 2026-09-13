defmodule Udo.Repo.Migrations.CreateBrandLocations do
  use Ecto.Migration

  def change do
    create table(:brand_locations, primary_key: false) do
      add :id, :string, primary_key: true
      add :brand_id, references(:brands, type: :string, on_delete: :delete_all)
      add :brand_type, :string
      add :store_number, :string
      add :name, :string
      add :address, :string
      add :city, :string
      add :state, :string
      add :zip_code, :string
      add :country, :string
      add :latitude, :float
      add :longitude, :float
      add :hours, :map, default: "{}"
      add :delivery_radius, :float
      add :delivery_enabled, :boolean, default: true
      add :pickup_enabled, :boolean, default: true
      add :is_active, :boolean, default: true

      timestamps(type: :utc_datetime)
    end

    create index(:brand_locations, [:brand_id])
  end
end
