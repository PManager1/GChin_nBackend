defmodule Udo.Repo.Migrations.AddMenuFields do
  use Ecto.Migration

  # Restaurant menus (Udo.Menus): section + item order, and per-item modifier groups.
  def change do
    alter table(:brand_aisles) do
      add_if_not_exists :position, :integer
    end

    alter table(:brand_products) do
      add_if_not_exists :position, :integer
    end

    alter table(:products) do
      add_if_not_exists :modifier_data, :map
    end
  end
end
