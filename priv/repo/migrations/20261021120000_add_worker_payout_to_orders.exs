defmodule Udo.Repo.Migrations.AddWorkerPayoutToOrders do
  use Ecto.Migration

  # Additive only. The worker's pay for the job and its Stripe transfer (Udo.Payments.Payouts).
  # Set when the order finishes (delivered, or cancelled by an admin after the driver shopped);
  # NULL on older orders, which the payout job never pays.
  #   payout_status:  on_hold | pending | processing | paid | failed | waiting_for_account |
  #                   needs_review | resolved
  #   payout_details: attempts, next_try_at, last_error, paid_cents, short_cents, started_at,
  #                   finished_at
  # restaurant_ordered_at: when U-DO placed the order at the restaurant (the Stagehand step,
  # not built yet). After it, the customer can't cancel (Udo.Picking.can_cancel?/1).
  def change do
    alter table(:orders) do
      add :worker_pay_cents, :integer
      add :payout_status, :text
      add :transfer_id, :text
      add :payout_details, :map
      add :restaurant_ordered_at, :utc_datetime
    end

    create unique_index(:orders, [:transfer_id], where: "transfer_id IS NOT NULL")
    # The payout job looks only at open payouts.
    create index(:orders, [:payout_status], name: :orders_open_payout_idx,
                   where: "payout_status IS NOT NULL AND payout_status NOT IN ('paid', 'resolved')")
  end
end
