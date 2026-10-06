defmodule Udo.Repo.Migrations.AddPickingFields do
  use Ecto.Migration

  # Live picking (worker app ⇄ customer tracking). Columns only, no new tables:
  # item pick state lives inside orders.items_snapshot.
  def up do
    alter table(:orders) do
      add :shopper_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :claimed_at, :utc_datetime
      add :released_at, :utc_datetime
      add :release_reason, :string
      add :last_pick_activity_at, :utc_datetime
      add :picking_completed_at, :utc_datetime
      add :delivered_at, :utc_datetime
      add :cancelled_at, :utc_datetime
      add :cancel_reason, :text
      add :cancelled_by, :string
      add :next_deadline_at, :utc_datetime
      add :repush_at, :utc_datetime
      add :estimated_total, :decimal, precision: 10, scale: 2
      add :checkout_totals, :map
      add :final_adjustments, :map, default: "[]"
      add :rev, :integer, null: false, default: 0
    end

    create index(:orders, [:shopper_id])
    create index(:orders, [:status, :shopper_id])
    create index(:orders, [:next_deadline_at], where: "next_deadline_at IS NOT NULL")
    create index(:orders, [:last_pick_activity_at], where: "status = 'picking'")

    create index(:orders, [:released_at],
             where: "status IN ('pending','placed','confirmed','accepted')"
           )

    # Every existing item gets a stable id, so edits never go by array position.
    execute("""
    UPDATE orders o
    SET items_snapshot = sub.items
    FROM (
      SELECT id,
             jsonb_agg(
               CASE WHEN e ? 'line_id' THEN e
                    ELSE e || jsonb_build_object('line_id', gen_random_uuid()::text)
               END
               ORDER BY ord
             ) AS items
      FROM orders,
           jsonb_array_elements(
             CASE WHEN jsonb_typeof(items_snapshot) = 'array' THEN items_snapshot ELSE '[]'::jsonb END
           ) WITH ORDINALITY AS t(e, ord)
      GROUP BY id
    ) sub
    WHERE o.id = sub.id
    """)

    # Web carts never stored which catalog product an item was.
    alter table(:cart_items) do
      add :product_id, :string
    end

    # Set per product (SUS upload tool). Not backfilled here: check the real
    # unit_of_measure values first, then flag loose-weight items by hand.
    alter table(:products) do
      add :sold_by_weight, :boolean, null: false, default: false
    end

    # "sandbox" or "production"; nil = the server's APNS_MODE.
    alter table(:device_tokens) do
      add :apns_env, :string
    end
  end

  def down do
    alter table(:device_tokens), do: remove(:apns_env)
    alter table(:products), do: remove(:sold_by_weight)
    alter table(:cart_items), do: remove(:product_id)

    drop index(:orders, [:released_at])
    drop index(:orders, [:last_pick_activity_at])
    drop index(:orders, [:next_deadline_at])
    drop index(:orders, [:status, :shopper_id])
    drop index(:orders, [:shopper_id])

    alter table(:orders) do
      remove :rev
      remove :final_adjustments
      remove :checkout_totals
      remove :estimated_total
      remove :repush_at
      remove :next_deadline_at
      remove :cancelled_by
      remove :cancel_reason
      remove :cancelled_at
      remove :delivered_at
      remove :picking_completed_at
      remove :last_pick_activity_at
      remove :release_reason
      remove :released_at
      remove :claimed_at
      remove :shopper_id
    end

    # line_ids stay on items: harmless extra keys.
  end
end
