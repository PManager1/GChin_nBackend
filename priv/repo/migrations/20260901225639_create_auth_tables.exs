defmodule Udo.Repo.Migrations.CreateAuthTables do
  use Ecto.Migration

  def change do
    create table(:otp_codes) do
      add :identifier, :string, null: false
      add :mode, :string, null: false
      add :code_hash, :string, null: false
      add :attempts, :integer, null: false, default: 0
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:otp_codes, [:identifier, :mode])

    create table(:login_tokens) do
      add :token, :string, null: false
      add :user_id, :binary_id, null: false
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:login_tokens, [:token])
  end
end
