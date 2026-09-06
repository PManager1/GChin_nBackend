defmodule Udo.Repo.Migrations.CreateHabits do
  use Ecto.Migration

  def change do
    create table(:habits, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :activity_type, :string, null: false
      add :timestamp, :utc_datetime, null: false
      add :duration, :integer
      add :notes, :text
      add :mood_rating, :integer
      add :user_id, references(:users, on_delete: :delete_all, type: :binary_id), null: false

      timestamps()
    end

    create index(:habits, [:user_id])
    create index(:habits, [:timestamp])
  end
end
