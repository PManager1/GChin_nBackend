defmodule Udo.Repo.Migrations.CreateCarts do
  use Ecto.Migration

  def change do
    create table(:carts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :brand_id, :string, null: false
      add :brand_name, :string
      add :brand_logo_url, :string
      timestamps(type: :utc_datetime)
    end
    create unique_index(:carts, [:user_id, :brand_id])

    create table(:cart_items, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :cart_id, references(:carts, type: :binary_id, on_delete: :delete_all), null: false
      add :product_key, :string, null: false
      add :name, :string
      add :description, :string
      add :price, :decimal
      add :image_url, :string
      add :quantity, :integer, null: false, default: 0
      timestamps(type: :utc_datetime)
    end
    create unique_index(:cart_items, [:cart_id, :product_key])
  end
end
