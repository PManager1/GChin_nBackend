defmodule Udo.Repo.Migrations.RemoveProfileImageUrlFromUsers do
  use Ecto.Migration

  def change do
    alter table(:users) do
      remove :profile_image_url
    end
  end
end
