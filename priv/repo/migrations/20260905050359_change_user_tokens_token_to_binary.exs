defmodule Udo.Repo.Migrations.ChangeUserTokensTokenToBinary do
  use Ecto.Migration

  def change do
    execute "TRUNCATE user_tokens"
    execute "ALTER TABLE user_tokens ALTER COLUMN token TYPE bytea USING token::bytea"
  end
end
