defmodule Udo.Auth.LoginToken do
  use Ecto.Schema
  import Ecto.Changeset

  schema "login_tokens" do
    field :token, :string
    field :user_id, :binary_id
    field :expires_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def changeset(login_token, attrs) do
    login_token
    |> cast(attrs, [:token, :user_id, :expires_at])
    |> validate_required([:token, :user_id, :expires_at])
    |> unique_constraint(:token)
  end
end
