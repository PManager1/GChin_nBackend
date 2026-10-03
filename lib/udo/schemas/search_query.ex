defmodule Udo.Search.SearchQuery do
  use Ecto.Schema

  # One row per user per normalized query; `query` keeps the last typed form.
  # Written only through Udo.Search (user_id is never cast from params).
  schema "search_queries" do
    field :user_id, :binary_id
    field :normalized_query, :string
    field :query, :string
    field :count, :integer, default: 1
    field :last_used_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end
end
