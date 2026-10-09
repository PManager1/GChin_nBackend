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


  # Sessions slide: every use pushes the expiry back to 90 days out (see
  # Udo.Accounts.get_user_by_session_token/1), so active users never get logged out.
  @session_days 90

  @doc "Expiry for a session used (or created) at `now`."
  def session_expiry(now \\ DateTime.utc_now()),
    do: now |> DateTime.add(@session_days, :day) |> DateTime.truncate(:second)

  @doc "Builds a session token and its raw string for the given user with an optional context."
  def build_session_token(user, context \\ "session") do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    expires_at = session_expiry()

    user_token = %__MODULE__{token: token, context: context, user_id: user.id, expires_at: expires_at}
    {token, user_token}
  end

end
