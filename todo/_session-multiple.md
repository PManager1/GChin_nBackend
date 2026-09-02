Yes, that warning is spot on. If you only have a single session_token column directly on the users table, signing into your mobile app will instantly invalidate your web browser session (and vice versa) because it overwrites the exact same database field.

Implementing the standard user_tokens table pattern solves this by allowing multiple rows per user, keyed by device context like "web" or "mobile".

To transition your current project to support multi-device sessions cleanly, here are the exact steps to implement this now:

1. Create the Migration
Generate a new migration for the tokens table in your terminal:

Bash
mix ecto.gen.migration create_user_tokens
Open the generated migration file in priv/repo/migrations/ and fill it out:

Elixir
defmodule Udo.Repo.Migrations.CreateUserTokens do
  use Ecto.Migration

  def change do
    create table(:user_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :token, :binary, null: false
      add :context, :string, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:user_tokens, [:user_id])
    create unique_index(:user_tokens, [:context, :token])
  end
end
2. Create the Schema and Auth Functions
Make sure your context/auth module handles token generation with context parameters. Update your token handling logic (e.g., inside your auth layer) to support multi-device splits:

Elixir
defmodule Udo.Accounts.UserToken do
  use Ecto.Schema
  import Ecto.Query

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "user_tokens" do
    field :token, :binary
    field :context, :string
    belongs_to :user, Udo.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
And update your token generation and lookup logic:

Elixir
def generate_session_token(user, context \\ "web") do
  token = :crypto.strong_rand_bytes(32)
  
  %Udo.Accounts.UserToken{}
  |> Ecto.Changeset.change(user_id: user.id, token: token, context: context)
  |> Udo.Repo.insert!()

  Base.url_encode64(token, padding: false)
end

def get_user_by_session_token(encoded_token) do
  with {:ok, token} <- Base.url_decode64(encoded_token, padding: false) do
    Udo.Repo.one(
      from ut in Udo.Accounts.UserToken,
      where: ut.token == ^token,
      join: u in assoc(ut, :user),
      select: u
    )
  else
    :error -> nil
  end
end

def logout(encoded_token) do
  with {:ok, token} <- Base.url_decode64(encoded_token, padding: false) do
    Udo.Repo.delete_all(
      from ut in Udo.Accounts.UserToken,
      where: ut.token == ^token
    )
  end
  :ok
end
By putting this structure in place now, your web sessions and future mobile app sessions will coexist seamlessly without booting each other out.