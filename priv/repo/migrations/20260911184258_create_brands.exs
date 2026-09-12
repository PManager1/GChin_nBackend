defmodule Udo.Repo.Migrations.CreateBrands do
  use Ecto.Migration

  def change do
    create table(:brands, primary_key: false) do
      add :id, :string, primary_key: true
      add :name, :string, null: false
      add :brand_type, :string
      add :logo_url, :text
      add :banner_url, :text
      add :is_active, :boolean, default: true
      add :countries, {:array, :string}, default: []
      add :tags, {:array, :string}, default: []
      add :carousel_images, {:array, :text}, default: []
      add :accept_online_orders, :boolean, default: true
      add :bot_ordering, :boolean, default: false
      add :manual_location_count, :integer, default: 0
      add :automation_status, :string
      add :automation_notes, :text

      timestamps()
    end
  end
end
