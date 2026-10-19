defmodule Udo.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "users" do
    field :phone, :string
    field :email, :string
    field :hashed_password, :string

    # Referral code (see Udo.Referrals). Every new user gets a random one on insert.
    field :referral_code, :string, autogenerate: {Udo.Referrals, :generate_code, []}
    field :previous_code, :string
    field :referral_code_changed_at, :utc_datetime_usec
    field :referral_disabled_at, :utc_datetime_usec

    # in User schema
    # has_one :profile, Udo.Accounts.Profile
    has_one :profile, Udo.Accounts.Profile, foreign_key: :id, references: :id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def phone_changeset(user, attrs) do
    user
    |> cast(attrs, [:phone])
    |> validate_required([:phone])
    |> unique_constraint(:phone)
  end

  @doc false
  def email_changeset(user, attrs) do
    user
    |> cast(attrs, [:email])
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+$/, message: "must have the @ sign and no spaces")
    |> unique_constraint(:email)
  end


  def profile_image_changeset(user, attrs) do
    user
    |> cast(attrs, [:profile_image_url])
    |> validate_required([:profile_image_url])
    |> validate_format(:profile_image_url, ~r/^https:\/\//, message: "must be a valid URL")
  end

  # No general changeset on purpose: phone and email change only through a verified
  # code (phone_changeset/email_changeset at signup). Profile fields live on Profile.

end
