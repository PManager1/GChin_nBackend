defmodule Udo.Accounts.UserToken do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "user_tokens" do
    field :token, :string
    field :context, :string
    field :expires_at, :utc_datetime
    belongs_to :user, Udo.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end


  @doc "Builds a session token and its raw string for the given user with an optional context."
  def build_session_token(user, context \\ "session") do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    # Set an explicit expiration time (e.g., 60 days from now)
    expires_at = DateTime.utc_now() |> DateTime.add(60, :day) |> DateTime.truncate(:second)

    user_token = %__MODULE__{token: token, context: context, user_id: user.id, expires_at: expires_at}
    {token, user_token}
  end

end
