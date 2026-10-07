defmodule Udo.Repo.Migrations.AddPaymentFieldsToOrders do
  use Ecto.Migration

  # Stripe card hold per order (manual-capture PaymentIntent). One order per intent.
  def change do
    alter table(:orders) do
      add :payment_intent_id, :string
      add :authorized_cents, :integer
    end

    create unique_index(:orders, [:payment_intent_id], where: "payment_intent_id IS NOT NULL")
  end
end
