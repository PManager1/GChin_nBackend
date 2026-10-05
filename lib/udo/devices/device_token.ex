defmodule Udo.Devices.DeviceToken do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "device_tokens" do
    field :token, :string
    field :platform, :string
    field :app, :string
    belongs_to :user, Udo.Accounts.User
    belongs_to :user_token, Udo.Accounts.UserToken

    timestamps(type: :utc_datetime)
  end

  def changeset(device_token, attrs) do
    device_token
    |> cast(attrs, [:token, :platform, :app, :user_id, :user_token_id])
    |> validate_required([:token, :platform, :app, :user_id, :user_token_id])
    |> validate_inclusion(:platform, ["ios", "android"])
    |> validate_inclusion(:app, ["pro", "udo"])
    |> validate_length(:token, max: 4096)
    |> unique_constraint(:token)
  end
end
