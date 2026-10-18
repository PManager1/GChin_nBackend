defmodule Udo.Accounts.Profile do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  # Force timestamps to use UTC DateTime with timezone
  @timestamps_opts [type: :utc_datetime]

  schema "profiles" do
    field :profile_image_url, :string
    field :first_name, :string
    field :last_name, :string
    # Contact email (from /claimstore). Not the login email: that is users.email (Supabase).
    field :email, :string
    # Saved card (Udo.Payments.save_card/2). Not in changeset/2: only payments writes these.
    field :stripe_customer_id, :string
    field :saved_payment_method, :map
    # The worker's Stripe Connect Express account (Udo.Payments.Payouts). Only payouts writes it.
    field :stripe_connected_acct_id, :string

    # belongs_to :user, Udo.Accounts.User, foreign_key: :user_id
    belongs_to :user, Udo.Accounts.User, define_field: false

    # timestamps()
    timestamps(inserted_at: :created_at, updated_at: :updated_at)
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:profile_image_url, :first_name, :last_name])
    |> validate_format(:profile_image_url, ~r/^https:\/\//, message: "must be a valid URL")
  end
end
