defmodule Udo.Accounts.Profile do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "profiles" do
    field :profile_image_url, :string
    field :first_name, :string
    field :last_name, :string
    field :phone_number, :string

    belongs_to :user, Udo.Accounts.User, foreign_key: :user_id

    timestamps()
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:user_id, :profile_image_url, :first_name, :last_name, :phone_number])
    |> validate_required([:user_id])
    |> validate_format(:profile_image_url, ~r/^https:\/\//, message: "must be a valid URL")
    |> unique_constraint(:user_id)
  end
end
