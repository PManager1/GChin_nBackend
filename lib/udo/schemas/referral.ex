defmodule Udo.Referrals.Referral do
  @moduledoc """
  One row per referred person: who referred them, with which code, and whether
  the referral is pending, qualified or rejected. See Udo.Referrals.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @foreign_key_type :binary_id

  @roles [:restaurant, :driver, :customer]

  schema "referrals" do
    belongs_to :referrer, Udo.Accounts.User
    belongs_to :referred, Udo.Accounts.User
    field :code_used, :string
    field :referrer_role, Ecto.Enum, values: @roles
    field :referred_role, Ecto.Enum, values: @roles
    field :status, Ecto.Enum, values: [:pending, :qualified, :rejected], default: :pending
    field :source, Ecto.Enum, values: [:qr, :link, :manual]
    field :note, :string
    field :reviewed_by, :binary_id
    field :referred_at, :utc_datetime_usec
    field :qualified_at, :utc_datetime_usec
    field :qualified_by, Ecto.Enum, values: [:order, :delivery, :admin]
    field :qualifying_order_id, :binary_id
    field :rejected_at, :utc_datetime_usec
    field :flagged_at, :utc_datetime_usec
    # Personal data: keep ~90 days for fraud review, then set to nil.
    field :signup_ip, :string

    timestamps(type: :utc_datetime_usec)
  end

  def roles, do: @roles

  @doc "A new referral, made at signup."
  def create_changeset(referral, attrs) do
    referral
    |> cast(attrs, [
      :referrer_id,
      :referred_id,
      :code_used,
      :referrer_role,
      :referred_role,
      :status,
      :source,
      :note,
      :referred_at,
      :rejected_at,
      :flagged_at,
      :signup_ip
    ])
    |> validate_required([:referrer_id, :referred_id, :code_used, :referrer_role, :referred_role, :source])
    |> update_change(:code_used, &String.upcase/1)
    |> check_constraint(:referred_id, name: :referrals_no_self, message: "can't refer yourself")
    |> unique_constraint(:referred_id, name: :referrals_referred_id_uniq)
  end
end
