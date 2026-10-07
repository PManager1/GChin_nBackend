defmodule Udo.Repo.Migrations.AddChatLinksToMessages do
  use Ecto.Migration

  # Additive only: a message can point at an order line (item thumbnail in chat),
  # and system lines ("Jay suggested a replacement for Butter") are told apart by kind.
  def change do
    alter table(:messages) do
      add :line_id, :string
      add :kind, :string, null: false, default: "text"
    end

    # Unread counts: the other side's messages not read yet, per order.
    create index(:messages, [:order_id, :sender_id], where: "read_at IS NULL", name: :messages_unread_idx)
  end
end
