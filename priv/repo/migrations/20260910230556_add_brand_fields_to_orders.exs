defmodule Udo.Repo.Migrations.AddBrandFieldsToOrders do
  use Ecto.Migration

  def change do
    alter table(:orders) do
      add :brand_name, :string
      add :brand_logo_url, :string
    end
  end
end
