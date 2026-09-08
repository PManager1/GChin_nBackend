defmodule Udo.Repo.Migrations.CreateAddresses do
  use Ecto.Migration

  def change do
    # Drop the old incomplete table first
    drop_if_exists table(:addresses)

    # Recreate addresses with all necessary columns
    create table(:addresses, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :display, :string, null: false
      add :address_type, :string, null: false
      add :unit_number, :string
      add :instructions, :string
      add :delivery_preference, :string
      add :is_gifting, :boolean, default: false, null: false
      add :is_default, :boolean, default: true, null: false

      timestamps()
    end

    create index(:addresses, [:user_id])
  end
end
