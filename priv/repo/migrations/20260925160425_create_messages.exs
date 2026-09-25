defmodule Udo.Repo.Migrations.CreateMessages do
  use Ecto.Migration

  def change do
    create table(:messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_id, references(:orders, on_delete: :delete_all, type: :binary_id), null: false
      add :sender_id, references(:users, on_delete: :nilify_all, type: :binary_id), null: false
      add :recipient_id, references(:users, on_delete: :nilify_all, type: :binary_id)
      add :sender_role, :string, null: false # "customer", "driver", or "system"
      add :body, :text, null: false
      add :image_url, :string
      add :read_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:messages, [:order_id])
    create index(:messages, [:sender_id])
    create index(:messages, [:recipient_id])
  end
end
