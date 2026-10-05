defmodule Udo.Repo.Migrations.MessagesImageSupport do
  use Ecto.Migration

  def change do
    alter table(:messages) do
      # Image-only messages have no body.
      modify :body, :text, null: true, from: {:text, null: false}
      modify :image_url, :text, from: :string

      # Sender's location when an image was sent (audit / disputes). Staff only, never sent to clients.
      add :sender_lat, :float
      add :sender_lng, :float
      add :sender_accuracy_m, :float
    end

    # Keeps the 100-images-per-chat count cheap.
    create index(:messages, [:order_id],
             where: "image_url IS NOT NULL",
             name: :messages_order_images_idx
           )
  end
end
