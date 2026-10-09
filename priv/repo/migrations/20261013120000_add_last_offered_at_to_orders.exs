defmodule Udo.Repo.Migrations.AddLastOfferedAtToOrders do
  use Ecto.Migration

  # Additive only. When the order was last sent to online workers as an offer
  # (Udo.Orders.send_offer/2). The sweeper re-offers unclaimed orders every 2 minutes;
  # nil means never offered (orders placed before offers existed are never re-offered).
  def change do
    alter table(:orders) do
      add :last_offered_at, :utc_datetime
    end

    create index(:orders, [:last_offered_at],
             where: "shopper_id IS NULL AND last_offered_at IS NOT NULL",
             name: :orders_open_offers_idx
           )
  end
end
