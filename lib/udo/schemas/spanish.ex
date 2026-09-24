defmodule Udo.Spanish do
  @moduledoc """
  Spanish learner: schema + logic in one module.

  One row = one vocabulary entry for a user.
  mastery: 0 = not rated yet, 1..5 = user's rating.
  review_count: bumped every time the mastery is saved.
  """
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  alias Udo.Repo

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @timestamps_opts [type: :utc_datetime]

  schema "spanish_words" do
    field :english, :string
    field :spanish, :string
    field :sentence, :string, default: ""
    field :mastery, :integer, default: 0
    field :review_count, :integer, default: 0

    belongs_to :user, Udo.Accounts.User

    timestamps()
  end

  # ---------- Logic (called by the controller) ----------

  def list_words(user_id) do
    __MODULE__
    |> where([s], s.user_id == ^user_id)
    |> order_by([s], asc: s.mastery, asc: s.inserted_at)
    |> Repo.all()
  end

  def get_word(user_id, id) do
    # Cast first so a malformed id returns 404 instead of raising a 500.
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %__MODULE__{} = record <- Repo.get_by(__MODULE__, id: uuid, user_id: user_id) do
      {:ok, record}
    else
      _ -> {:error, :not_found}
    end
  end

  def create_word(user_id, attrs) do
    %__MODULE__{user_id: user_id}
    |> changeset(attrs)
    |> Repo.insert()
  end

  def update_word(user_id, id, attrs) do
    with {:ok, record} <- get_word(user_id, id) do
      record
      |> changeset(attrs)
      |> Repo.update()
    end
  end

  def delete_word(user_id, id) do
    with {:ok, record} <- get_word(user_id, id) do
      Repo.delete(record)
    end
  end

  # ---------- Validation ----------

  # user_id is never cast from params; it's set on the struct above.
  def changeset(record, attrs) do
    record
    |> cast(attrs, [:english, :spanish, :sentence, :mastery])
    |> trim_fields([:english, :spanish, :sentence])
    |> default_sentence()
    |> validate_required([:english, :spanish])
    |> validate_length(:english, max: 255)
    |> validate_length(:spanish, max: 255)
    |> validate_length(:sentence, max: 2000)
    |> validate_number(:mastery, greater_than_or_equal_to: 0, less_than_or_equal_to: 5)
    |> bump_reviews()
    |> unique_constraint(:english,
      name: :spanish_words_user_id_english_index,
      message: "already exists"
    )
  end

  defp trim_fields(changeset, fields) do
    Enum.reduce(fields, changeset, fn field, acc ->
      update_change(acc, field, fn
        value when is_binary(value) -> String.trim(value)
        value -> value
      end)
    end)
  end

  # Ecto turns "" into nil on cast; keep the column a plain empty string.
  defp default_sentence(changeset) do
    case get_field(changeset, :sentence) do
      nil -> put_change(changeset, :sentence, "")
      _ -> changeset
    end
  end

  defp bump_reviews(changeset) do
    case get_change(changeset, :mastery) do
      nil -> changeset
      _ -> put_change(changeset, :review_count, (get_field(changeset, :review_count) || 0) + 1)
    end
  end
end
