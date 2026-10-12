defmodule Udo.Repo.Migrations.AddTaxDetailsToOrders do
  use Ecto.Migration

  # Additive only. How the order's tax was worked out (Udo.Payments.calculate_tax/3):
  # source ("stripe", "fixed", "legacy"), the Stripe calculation id, the tax in cents and
  # each line's tax. nil on orders placed before this existed (they count as "legacy").
  def change do
    alter table(:orders) do
      add :tax_details, :map
    end
  end
end
