defmodule Udo.Repo.Migrations.CreateZoneInterests do
  use Ecto.Migration

  # Waitlist: people who tried to save an address outside our service area (or
  # while service was paused) and asked to be notified. Same fields as the Go
  # API's Mongo `zone_interests` collection, plus address/city for demand data.
  def change do
    create table(:zone_interests, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :email, :string
      add :phone, :string
      add :address, :text
      # Dedupe key: "city:<city>", else "zip:<zip>", else "pt:<lat>,<lng>". Never null,
      # so the unique index below always applies.
      add :area_key, :string, null: false
      add :city, :string
      add :zip_code, :string
      add :latitude, :float
      add :longitude, :float
      # "out_of_zone" or "paused"
      add :reason, :string, null: false, default: "out_of_zone"

      # inserted_at doubles as the consent timestamp
      timestamps(type: :utc_datetime)
    end

    create unique_index(:zone_interests, [:user_id, :area_key])
    create index(:zone_interests, [:zip_code])
    create index(:zone_interests, [:city])
  end
end
