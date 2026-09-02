defmodule Udo.Auth.OtpCode do
  use Ecto.Schema
  import Ecto.Changeset

  schema "otp_codes" do
    field :identifier, :string
    field :mode, :string
    field :code_hash, :string
    field :attempts, :integer, default: 0
    field :expires_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def changeset(otp_code, attrs) do
    otp_code
    |> cast(attrs, [:identifier, :mode, :code_hash, :attempts, :expires_at])
    |> validate_required([:identifier, :mode, :code_hash, :expires_at])
  end
end
