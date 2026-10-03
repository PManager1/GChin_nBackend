defmodule Udo.Repo.Migrations.CreateSearchHistoryTables do
  use Ecto.Migration

  # Per-user search history for the iOS search screen (SearchFood.swift).
  # Brand visits store only the brand id; name/logo/tags are joined from brands at read time.
  def change do
    create table(:search_queries) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :normalized_query, :string, null: false
      add :query, :string, null: false
      add :count, :integer, default: 1, null: false
      add :last_used_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:search_queries, [:user_id, :normalized_query])
    create index(:search_queries, [:user_id, :last_used_at])

    create table(:search_brand_visits) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :brand_id, references(:brands, type: :string, on_delete: :delete_all), null: false
      add :count, :integer, default: 1, null: false
      add :last_visited_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:search_brand_visits, [:user_id, :brand_id])
    create index(:search_brand_visits, [:user_id, :last_visited_at])
  end
end
