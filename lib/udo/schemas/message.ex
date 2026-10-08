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

    # "text", "voice", or "system" for lines the server writes ("Jay suggested a replacement for Butter").
    field :kind, :string, default: "text"
    # The order line this message is about (items_snapshot "line_id"), if any.
    field :line_id, :string

    # Where the sender was when they sent an image (audit only; not in MessageJSON).
    field :sender_lat, :float
    field :sender_lng, :float
    field :sender_accuracy_m, :float

    # Voice messages: the file is in the private R2 voice bucket. audio_key is never sent to clients.
    field :audio_key, :string
    field :duration_ms, :integer
    field :size_bytes, :integer
    field :played_at, :utc_datetime
    # Set when the retention sweep removed the file from R2.
    field :deleted_at, :utc_datetime
    field :reported_at, :utc_datetime
    belongs_to :reported_by, Udo.Accounts.User, foreign_key: :reported_by_id

    belongs_to :order, Udo.Orders.Order
    belongs_to :sender, Udo.Accounts.User, foreign_key: :sender_id
    belongs_to :recipient, Udo.Accounts.User, foreign_key: :recipient_id

    timestamps(type: :utc_datetime)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [
      :order_id,
      :sender_id,
      :recipient_id,
      :sender_role,
      :body,
      :image_url,
      :read_at,
      :kind,
      :line_id,
      :sender_lat,
      :sender_lng,
      :sender_accuracy_m,
      :audio_key,
      :duration_ms,
      :size_bytes
    ])
    |> validate_required([:order_id, :sender_id, :sender_role])
    |> validate_content()
    |> validate_length(:body, max: 2000)
    |> validate_inclusion(:sender_role, ["customer", "driver", "system"])
    |> validate_inclusion(:kind, ["text", "voice", "system"])
    |> validate_length(:line_id, max: 64)
  end

  # A voice message needs its file and length; any other message needs text, an image, or both.
  # cast/3 already turns "  " into nil.
  defp validate_content(changeset) do
    if get_field(changeset, :kind) == "voice" do
      validate_required(changeset, [:audio_key, :duration_ms, :size_bytes])
    else
      validate_body_or_image(changeset)
    end
  end

  defp validate_body_or_image(changeset) do
    if get_field(changeset, :body) || get_field(changeset, :image_url) do
      changeset
    else
      add_error(changeset, :body, "can't be blank")
    end
  end
end
