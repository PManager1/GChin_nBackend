defmodule Udo.Orders.Order do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "orders" do
    field :order_number, :string
    field :brand_id, :string
    field :brand_name, :string       # <-- Add this
    field :brand_logo_url, :string   # <-- Add this (optional for logos)
    field :status, :string, default: "pending"
    field :payment_status, :string, default: "unpaid"

    # Explicit Financial Breakdown
    field :subtotal, :decimal
    field :delivery_fee, :decimal
    field :service_fee, :decimal
    field :tax, :decimal
    field :tip, :decimal
    field :total_amount, :decimal

    # Details & Snapshots
    field :item_count, :integer, default: 0
    field :delivery_address, :map, default: %{}
    field :items_snapshot, {:array, :map}, default: []
    field :delivery_notes, :string

    # Live picking (Udo.Picking). Money in maps is two-decimal strings.
    field :claimed_at, :utc_datetime
    field :released_at, :utc_datetime
    field :release_reason, :string
    field :last_pick_activity_at, :utc_datetime
    field :picking_completed_at, :utc_datetime
    field :delivered_at, :utc_datetime
    field :cancelled_at, :utc_datetime
    field :cancel_reason, :string
    field :cancelled_by, :string
    field :next_deadline_at, :utc_datetime
    field :repush_at, :utc_datetime
    field :estimated_total, :decimal
    field :checkout_totals, :map
    # How the tax was worked out (Udo.Payments.calculate_tax/3): "source" (stripe | fixed |
    # legacy), "calculation_id", "tax_cents", "line_taxes". nil on older orders (legacy).
    field :tax_details, :map
    field :final_adjustments, {:array, :map}, default: []
    field :rev, :integer, default: 0

    # Stripe hold (manual capture). payment_status: unpaid | authorized | captured | failed | canceled | refunded
    field :payment_intent_id, :string
    field :authorized_cents, :integer
    # Support sets this (open complaint or chargeback): the order's voice files are never auto-deleted.
    field :evidence_hold, :boolean, default: false
    # Last time online workers were sent this order as an offer (Udo.Orders.send_offer/2).
    field :last_offered_at, :utc_datetime
    # Proof of delivery (Udo.Picking.deliver/3). The no-photo reason is for admins only.
    field :delivery_photo_url, :string
    field :delivery_proof_note, :string
    field :delivery_no_photo_reason, :string
    # The worker's pay and its Stripe transfer (Udo.Payments.Payouts). Set when the order becomes
    # "completed"; nil on older orders (never paid by the payout job).
    field :worker_pay_cents, :integer
    field :payout_status, :string
    field :transfer_id, :string
    field :payout_details, :map
    # When U-DO placed the order at the restaurant (the Stagehand step, not built yet). After it,
    # the customer can't cancel (Udo.Picking.can_cancel?/1).
    field :restaurant_ordered_at, :utc_datetime

    belongs_to :user, Udo.Accounts.User
    belongs_to :shopper, Udo.Accounts.User

    timestamps()
  end

  # Once an order exists these change only through Udo.Picking (pick_changeset/2),
  # so no other code path can bypass the picking rules.
  @guarded [:status, :items_snapshot, :subtotal, :tax, :total_amount, :payment_status,
            :payment_intent_id, :authorized_cents, :tax_details]

  @pick_fields [
    :status,
    :items_snapshot,
    :item_count,
    :subtotal,
    :tax,
    :total_amount,
    :estimated_total,
    :shopper_id,
    :claimed_at,
    :released_at,
    :release_reason,
    :last_pick_activity_at,
    :picking_completed_at,
    :delivered_at,
    :cancelled_at,
    :cancel_reason,
    :cancelled_by,
    :next_deadline_at,
    :repush_at,
    :checkout_totals,
    :final_adjustments,
    :rev,
    :payment_status,
    :delivery_photo_url,
    :delivery_proof_note,
    :delivery_no_photo_reason,
    # Set when the order finishes (Udo.Payments.Payouts.on_finished/2); later moves are Payouts' own.
    :worker_pay_cents,
    :payout_status,
    :payout_details,
    # Picking writes the final Stripe tax, or "tax pending", here (Udo.Picking.finish).
    :tax_details
  ]

  def changeset(order, attrs) do
    order
    |> cast(attrs, [
      :user_id,
      :brand_id,
      :brand_name,        # <-- Add here
      :brand_logo_url,    # <-- Add here
      :status,
      :payment_status,
      :subtotal,
      :delivery_fee,
      :service_fee,
      :tax,
      :tip,
      :total_amount,
      :item_count,
      :delivery_address,
      :items_snapshot,
      :delivery_notes,
      :payment_intent_id,
      :authorized_cents,
      :tax_details
    ])
    |> validate_required([
      :user_id,
      :brand_id,
      :brand_name,        # <-- Add here
      :subtotal,
      :delivery_fee,
      :service_fee,
      :tax,
      :tip,
      :total_amount,
      :delivery_address,
      :items_snapshot
    ])
    |> generate_order_number()
    |> unique_constraint(:order_number)
    |> unique_constraint(:payment_intent_id)
    |> guard_picking_fields()
  end

  @doc "The only changeset for status, items and money after an order is placed. Used by Udo.Picking."
  def pick_changeset(order, attrs) do
    order
    |> cast(attrs, @pick_fields)
    |> validate_status_move(order.status)
  end

  defp guard_picking_fields(%{data: %{__meta__: %{state: :loaded}}} = changeset) do
    Enum.reduce(@guarded, changeset, fn field, cs ->
      if Map.has_key?(cs.changes, field),
        do: add_error(cs, field, "is managed by Udo.Picking", reason: :use_picking_module),
        else: cs
    end)
  end

  defp guard_picking_fields(changeset), do: changeset

  defp validate_status_move(changeset, from) do
    case fetch_change(changeset, :status) do
      {:ok, to} ->
        if Udo.Orders.Status.advance?(from, to),
          do: changeset,
          else: add_error(changeset, :status, "cannot move from %{from} to %{to}", from: from, to: to)

      :error ->
        changeset
    end
  end

  # "ALDI-89EC78": store name (uppercase, letters/digits only, max 10) + 6 hex chars.
  defp generate_order_number(changeset) do
    case get_field(changeset, :order_number) do
      nil ->
        code = :crypto.strong_rand_bytes(3) |> Base.encode16()
        prefix = order_prefix(get_field(changeset, :brand_name))
        put_change(changeset, :order_number, "#{prefix}-#{code}")

      _ ->
        changeset
    end
  end

  defp order_prefix(name) when is_binary(name) do
    case name |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "") |> String.slice(0, 10) do
      "" -> "UDO"
      prefix -> prefix
    end
  end

  defp order_prefix(_), do: "UDO"
end
