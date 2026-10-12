defmodule Udo.Lead do
  @moduledoc """
  Someone who asked us to get in touch (see Udo.Leads). `source` says where from
  (`talk_to_jay`, later ads/forms), `kind` who they are. Anything that differs by
  source goes in `data` (4 KB max, so nobody can dump big payloads into it).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @kinds ~w(restaurant driver customer other)
  @statuses ~w(open done)
  @data_max_bytes 4_096

  schema "leads" do
    field :source, :string
    field :kind, :string
    field :name, :string
    field :phone, :string
    field :email, :string
    field :status, :string, default: "open"
    field :checked_at, :utc_datetime_usec
    field :checked_by, :binary_id
    field :data, :map, default: %{}

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  def kinds, do: @kinds

  def changeset(lead, attrs) do
    lead
    |> cast(attrs, [:source, :kind, :name, :phone, :email, :data])
    |> validate_required([:source, :kind, :name])
    |> validate_length(:source, max: 30)
    |> validate_length(:name, max: 60)
    |> validate_format(:phone, ~r/^\d{10}$/)
    |> validate_length(:email, max: 160)
    |> validate_inclusion(:kind, @kinds)
    |> validate_inclusion(:status, @statuses)
    |> validate_change(:data, fn :data, data ->
      if byte_size(Jason.encode!(data)) > @data_max_bytes,
        do: [data: "is too big (max 4 KB)"],
        else: []
    end)
  end
end
