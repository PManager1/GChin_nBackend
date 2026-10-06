defmodule Udo.Repo.Migrations.BackfillBrandAisleCategoryIds do
  use Ecto.Migration

  # Data fix only. Imports never stored category_id on brand_aisles (only on each product),
  # so items added from the iOS app got products.category_id = NULL and showed under "Other"
  # on the customer gstore, which groups by products.category_id. Safe to re-run.
  def up do
    # 1. Each aisle takes the category most of its products use.
    execute("""
    UPDATE brand_aisles a
    SET category_id = sub.category_id
    FROM (
      SELECT DISTINCT ON (bp.brand_aisle_id) bp.brand_aisle_id, p.category_id
      FROM brand_products bp
      JOIN products p ON p.id = bp.product_id
      WHERE bp.brand_aisle_id IS NOT NULL AND p.category_id IS NOT NULL
      GROUP BY bp.brand_aisle_id, p.category_id
      ORDER BY bp.brand_aisle_id, count(*) DESC
    ) sub
    WHERE a.id = sub.brand_aisle_id AND a.category_id IS NULL
    """)

    # 2. Products with no category take their aisle's.
    execute("""
    UPDATE products p
    SET category_id = a.category_id
    FROM brand_products bp
    JOIN brand_aisles a ON a.id = bp.brand_aisle_id
    WHERE bp.product_id = p.id AND p.category_id IS NULL AND a.category_id IS NOT NULL
    """)
  end

  def down, do: :ok
end
