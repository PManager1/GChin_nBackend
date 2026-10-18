defmodule Udo.MoneyEvent do
  @moduledoc """
  One money event (Udo.Payments.Payouts writes them): a payout step by the system
  (`actor: "system"`), an admin money action on an order (approve, refund, top-up, take-back,
  ...), or a change of a payout setting (no order; old/new value in `details`).

  Rows can't be changed or deleted: a database trigger allows only filling an empty
  `stripe_id` and/or `result` (the Stripe answer comes after the row is written). `token` is
  one per admin confirm box: the unique index makes a second click do nothing.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "money_events" do
    belongs_to :order, Udo.Orders.Order
    field :type, :string
    field :actor, :string
    field :cents, :integer
    field :reason, :string
    field :token, :string
    field :details, :map
    field :stripe_id, :string
    field :result, :string

    timestamps(updated_at: false, type: :utc_datetime)
  end
end
