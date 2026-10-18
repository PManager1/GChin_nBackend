defmodule Udo.Repo.Migrations.CreateMoneyEvents do
  use Ecto.Migration

  # Every money event (Udo.Payments.Payouts): by an admin or by the system ("system").
  # Payout steps, admin money actions on an order (approve, refund, top-up, take-back, ...)
  # and changes of the payout settings (order_id NULL, old/new value in details).
  #
  # History can't be changed: a trigger refuses DELETE, and refuses UPDATE unless it only
  # fills stripe_id and/or result that were still empty (the Stripe answer arrives after the
  # row is written). on_delete: :restrict keeps an order with money events from being deleted.
  def up do
    create table(:money_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_id, references(:orders, type: :binary_id, on_delete: :restrict)
      add :type, :text, null: false
      add :actor, :text, null: false
      add :cents, :integer
      add :reason, :text
      add :token, :text
      add :details, :map
      add :stripe_id, :text
      add :result, :text
      timestamps(updated_at: false, type: :utc_datetime)
    end

    create unique_index(:money_events, [:token], where: "token IS NOT NULL")
    create index(:money_events, [:order_id])

    execute """
    CREATE OR REPLACE FUNCTION money_events_locked() RETURNS trigger AS $$
    BEGIN
      IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'money_events rows can not be deleted';
      END IF;

      IF NEW.id IS DISTINCT FROM OLD.id OR NEW.order_id IS DISTINCT FROM OLD.order_id
         OR NEW.type IS DISTINCT FROM OLD.type OR NEW.actor IS DISTINCT FROM OLD.actor
         OR NEW.cents IS DISTINCT FROM OLD.cents OR NEW.reason IS DISTINCT FROM OLD.reason
         OR NEW.token IS DISTINCT FROM OLD.token OR NEW.details IS DISTINCT FROM OLD.details
         OR NEW.inserted_at IS DISTINCT FROM OLD.inserted_at
         OR (OLD.stripe_id IS NOT NULL AND NEW.stripe_id IS DISTINCT FROM OLD.stripe_id)
         OR (OLD.result IS NOT NULL AND NEW.result IS DISTINCT FROM OLD.result) THEN
        RAISE EXCEPTION 'money_events rows can not be changed (only an empty stripe_id or result can be filled)';
      END IF;

      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER money_events_locked
    BEFORE UPDATE OR DELETE ON money_events
    FOR EACH ROW EXECUTE FUNCTION money_events_locked()
    """
  end

  def down do
    execute "DROP TRIGGER IF EXISTS money_events_locked ON money_events"
    execute "DROP FUNCTION IF EXISTS money_events_locked()"
    drop table(:money_events)
  end
end
