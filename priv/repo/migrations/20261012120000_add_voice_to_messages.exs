defmodule Udo.Repo.Migrations.AddVoiceToMessages do
  use Ecto.Migration

  # Additive only: voice messages are kind "voice" rows in messages, with the audio in the
  # private R2 voice bucket. orders.evidence_hold keeps an order's voice files past retention
  # (open complaint or chargeback).
  def change do
    alter table(:messages) do
      # R2 key in the voice bucket ("voice/<order_id>/<uuid>.m4a"). Never sent to clients.
      add :audio_key, :text
      add :duration_ms, :integer
      add :size_bytes, :integer
      add :played_at, :utc_datetime
      # File removed from R2 by the retention sweep; the row stays.
      add :deleted_at, :utc_datetime
      add :reported_at, :utc_datetime
      add :reported_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
    end

    alter table(:orders) do
      add :evidence_hold, :boolean, null: false, default: false
    end

    # Per-order, per-sender voice limits.
    create index(:messages, [:order_id, :sender_id],
             where: "kind = 'voice'",
             name: :messages_voice_idx
           )
  end
end
