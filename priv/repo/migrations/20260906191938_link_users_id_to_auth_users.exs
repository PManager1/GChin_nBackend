defmodule Udo.Repo.Migrations.LinkUsersIdToAuthUsers do
  use Ecto.Migration

  def change do
    # Optional but recommended: enforce the relationship at the DB level
    execute "ALTER TABLE users ADD CONSTRAINT users_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE",
            "ALTER TABLE users DROP CONSTRAINT users_id_fkey"
  end
end
