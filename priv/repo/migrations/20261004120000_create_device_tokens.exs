defmodule Udo.Repo.Migrations.CreateDeviceTokens do
  use Ecto.Migration

  # One row per logged-in device. Tied to the login session (user_tokens),
  # so logging out deletes the device row too.
  def change do
    create table(:device_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :user_token_id, references(:user_tokens, type: :binary_id, on_delete: :delete_all), null: false
      add :token, :text, null: false
      add :platform, :string, null: false # "ios" or "android"
      add :app, :string, null: false # "pro" (U-DO Pro) or "udo" (customer app)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:device_tokens, [:token])
    create index(:device_tokens, [:user_id])
    create index(:device_tokens, [:user_token_id])
  end
end
