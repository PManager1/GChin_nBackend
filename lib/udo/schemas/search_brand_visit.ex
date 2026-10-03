defmodule Udo.Search.SearchBrandVisit do
  use Ecto.Schema

  # One row per user per brand. Only the brand id is stored; name, logo and
  # tags are read from brands so renames and deactivations show up.
  schema "search_brand_visits" do
    field :user_id, :binary_id
    belongs_to :brand, Udo.Brands.Brand, type: :string
    field :count, :integer, default: 1
    field :last_visited_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end
end
