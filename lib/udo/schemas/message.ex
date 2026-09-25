defmodule Udo.Messages.Message do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "messages" do
    field :body, :string
    field :sender_role, :string
    field :image_url, :string
    field :read_at, :utc_datetime

    belongs_to :order, Udo.Orders.Order
    belongs_to :sender, Udo.Accounts.User, foreign_key: :sender_id
    belongs_to :recipient, Udo.Accounts.User, foreign_key: :recipient_id

    timestamps(type: :utc_datetime)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:order_id, :sender_id, :recipient_id, :sender_role, :body, :image_url, :read_at])
    |> validate_required([:order_id, :sender_id, :sender_role, :body])
    |> validate_inclusion(:sender_role, ["customer", "driver", "system"])
  end
end
