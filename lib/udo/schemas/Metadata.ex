defmodule Udo.Metadata do
  @moduledoc """
  Schema for the shared `metadata` table. Each row has a `type`
  ("polygon", "personalize", "brand_tags", "rateCard", ...) and its content in
  the `data` jsonb column. Contexts like Udo.Geofencing work with one type each.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, autogenerate: false}
  schema "metadata" do
    field :type, :string
    field :data, :map, default: %{}

    # Columns are timestamptz
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(metadata, attrs) do
    metadata
    |> cast(attrs, [:id, :type, :data])
    |> validate_required([:id, :type, :data])
    |> unique_constraint(:id, name: :metadata_pkey)
  end

  @doc """
  24-char hex id in the same format as the Mongo ObjectIds the existing rows
  were migrated with (4-byte timestamp + 8 random bytes).
  """
  def new_id do
    (<<System.system_time(:second)::32>> <> :crypto.strong_rand_bytes(8))
    |> Base.encode16(case: :lower)
  end
end
