defmodule Udo.Repo.Migrations.AllowDeletingUsersWithOrders do
  use Ecto.Migration

  # Both columns were NOT NULL with ON DELETE SET NULL, so deleting any user who had
  # ordered or sent a chat message failed. Now the order/message stays (for our
  # records) and only stops pointing to the deleted person. The foreign keys stay.
  def change do
    alter table(:orders) do
      modify :user_id, :binary_id, null: true, from: {:binary_id, null: false}
    end

    alter table(:messages) do
      modify :sender_id, :binary_id, null: true, from: {:binary_id, null: false}
    end
  end
end
