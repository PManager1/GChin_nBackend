defmodule Udo.Repo.Migrations.CreateSpanishWords do
  use Ecto.Migration

  def change do
    create table(:spanish_words, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :english, :string, null: false
      add :spanish, :string, null: false
      add :sentence, :text, null: false, default: ""
      add :mastery, :integer, null: false, default: 0
      add :review_count, :integer, null: false, default: 0
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    # One copy of each English word per user, case-insensitive.
    create unique_index(:spanish_words, [:user_id, "lower(english)"],
             name: :spanish_words_user_id_english_index
           )
  end
end
