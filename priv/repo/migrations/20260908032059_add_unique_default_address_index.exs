defmodule Udo.Repo.Migrations.AddUniqueDefaultAddressIndex do
  use Ecto.Migration

  def change do
    create unique_index(:addresses, [:user_id], where: "is_default = true", name: :addresses_user_id_default_index)
  end
end
