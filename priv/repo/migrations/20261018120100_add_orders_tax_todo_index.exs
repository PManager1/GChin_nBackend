defmodule Udo.Repo.Migrations.AddOrdersTaxTodoIndex do
  use Ecto.Migration

  # Built without locking the orders table (prod runs the same SQL by hand).
  @disable_ddl_transaction true
  @disable_migration_lock true

  # The tax tick finds orders with an open tax job (Udo.Payments.Tax): only those rows are indexed.
  def change do
    create_if_not_exists index(:orders, ["(tax_details->>'todo')"],
                           name: :orders_tax_todo_idx,
                           where: "tax_details->>'todo' IS NOT NULL",
                           concurrently: true
                         )
  end
end
