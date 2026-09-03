defmodule Udo.Accounts.UserToken do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "user_tokens" do
    field :token, :string
    field :context, :string
    belongs_to :user, Udo.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "Builds a session token and its raw string for the given user."
  # def build_session_token(user) do
  #   token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  #   user_token = %__MODULE__{token: token, context: "session", user_id: user.id}
  #   {token, user_token}
  # end

  @doc "Builds a session token and its raw string for the given user with an optional context."
  def build_session_token(user, context \\ "session") do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    user_token = %__MODULE__{token: token, context: context, user_id: user.id}
    {token, user_token}
  end

end
