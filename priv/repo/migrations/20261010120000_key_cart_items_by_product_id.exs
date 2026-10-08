defmodule Udo.Repo.Migrations.KeyCartItemsByProductId do
  use Ecto.Migration

  # Cart lines were keyed by a hash of brand, name and description. Menus reuse a
  # name in several sections at different prices (Party Wings vs Wings), so those
  # lines merged. Lines with a catalog product id are now keyed by it
  # (Udo.Carts.product_key/1); lines without one keep their hash key.
  #
  # Data only, no schema change. Two lines in one cart for the same product become
  # one, with the quantities added.
  def up do
    execute """
    WITH ranked AS (
      SELECT id,
             row_number() OVER (PARTITION BY cart_id, product_id ORDER BY inserted_at, id) AS rn,
             sum(quantity) OVER (PARTITION BY cart_id, product_id) AS total
      FROM cart_items
      WHERE product_id IS NOT NULL AND product_id <> ''
    )
    UPDATE cart_items c SET quantity = r.total
    FROM ranked r
    WHERE c.id = r.id AND r.rn = 1 AND c.quantity <> r.total
    """

    execute """
    DELETE FROM cart_items c
    USING (
      SELECT id,
             row_number() OVER (PARTITION BY cart_id, product_id ORDER BY inserted_at, id) AS rn
      FROM cart_items
      WHERE product_id IS NOT NULL AND product_id <> ''
    ) r
    WHERE c.id = r.id AND r.rn > 1
    """

    execute """
    UPDATE cart_items SET product_key = product_id
    WHERE product_id IS NOT NULL AND product_id <> '' AND product_key <> product_id
    """
  end

  # The old hash keys can't be rebuilt in SQL; keeping the new keys is harmless.
  def down, do: :ok
end
