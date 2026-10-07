defmodule Udo.CatalogSchema do
  @moduledoc """
  In production some tables come from Supabase (`products`, `brand_products`,
  `brand_aisles`, `categories`, `profiles`); migrations only add a few columns, so the test database has
  stubs. This adds every column the Ecto schemas expect (and string ids for the
  catalog). Test database only, idempotent, run once from test_helper.exs.
  """

  @tables [
    {"products", Udo.Products.Product, :string_id},
    {"brand_products", Udo.Brands.BrandProduct, :string_id},
    {"brand_aisles", Udo.Brands.BrandAisle, :string_id},
    {"categories", Udo.Products.Category, :string_id},
    {"profiles", Udo.Admin.AdminProfile, :keep_id}
  ]

  def ensure! do
    # Supabase-only table the store and catalog queries join (no stub in migrations).
    Udo.Repo.query!("CREATE TABLE IF NOT EXISTS categories (id text PRIMARY KEY)")

    for {table, schema, id} <- @tables do
      if id == :string_id, do: string_id!(table)

      for field <- schema.__schema__(:fields), field != :id do
        column = schema.__schema__(:field_source, field)
        type = sql_type(schema.__schema__(:type, field))
        Udo.Repo.query!(~s(ALTER TABLE #{table} ADD COLUMN IF NOT EXISTS "#{column}" #{type}))
      end
    end

    Udo.Repo.query!("ALTER TABLE brand_products ALTER COLUMN is_available SET DEFAULT true")
    :ok
  end

  defp sql_type(:string), do: "text"
  defp sql_type(:integer), do: "integer"
  defp sql_type(:float), do: "double precision"
  defp sql_type(:decimal), do: "numeric"
  defp sql_type(:boolean), do: "boolean"
  defp sql_type(:binary_id), do: "uuid"
  defp sql_type(:map), do: "jsonb"
  defp sql_type(t) when t in [:naive_datetime, :utc_datetime], do: "timestamp"
  defp sql_type({:array, :map}), do: "jsonb[]"
  defp sql_type({:array, _}), do: "text[]"
  defp sql_type(_), do: "text"

  defp string_id!(table) do
    %{rows: [[type]]} =
      Udo.Repo.query!(
        "SELECT data_type FROM information_schema.columns WHERE table_name = $1 AND column_name = 'id'",
        [table]
      )

    if type != "text" do
      Udo.Repo.query!("ALTER TABLE #{table} ALTER COLUMN id DROP DEFAULT, ALTER COLUMN id TYPE text")
    end
  end
end
