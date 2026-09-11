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

    belongs_to :user, Udo.Accounts.User

    timestamps()
  end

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
      :delivery_notes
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
  end

  defp generate_order_number(changeset) do
    case get_field(changeset, :order_number) do
      nil ->
        code = :crypto.strong_rand_bytes(3) |> Base.encode16()
        put_change(changeset, :order_number, "UDO-#{code}")

      _ ->
        changeset
    end
  end
end
