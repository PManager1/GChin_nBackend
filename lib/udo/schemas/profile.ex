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

    # belongs_to :user, Udo.Accounts.User, foreign_key: :user_id
    belongs_to :user, Udo.Accounts.User, define_field: false

    # timestamps()
    timestamps(inserted_at: :created_at, updated_at: :updated_at)
  end

  # def changeset(profile, attrs) do
  #   profile
  #   # |> cast(attrs, [:user_id, :profile_image_url, :first_name, :last_name, :phone_number])
  #   |> cast(attrs, [:user_id, :profile_image_url, :first_name, :last_name])
  #   |> validate_required([:user_id])
  #   |> validate_format(:profile_image_url, ~r/^https:\/\//, message: "must be a valid URL")
  #   |> unique_constraint(:user_id)
  # end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:profile_image_url, :first_name, :last_name])
    |> validate_format(:profile_image_url, ~r/^https:\/\//, message: "must be a valid URL")
  end
end
