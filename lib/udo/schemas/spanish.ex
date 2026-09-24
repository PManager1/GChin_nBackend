defmodule Udo.Habits.Habit do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @timestamps_opts [type: :utc_datetime]

  @valid_activities ["meditation", "smoking", "mood-check"]

  schema "habits" do
    field :activity_type, :string
    field :timestamp, :utc_datetime
    field :duration, :integer
    field :notes, :string, default: ""
    field :mood_rating, :integer

    belongs_to :user, Udo.Accounts.User

    timestamps()
  end

  def changeset(habit, attrs) do
    habit
    |> cast(attrs, [:activity_type, :timestamp, :duration, :notes, :mood_rating, :user_id])
    |> validate_required([:activity_type, :timestamp, :user_id])
    |> validate_inclusion(:activity_type, @valid_activities, message: "must be 'meditation', 'smoking', or 'mood-check'")
    |> validate_duration_by_activity()
    |> validate_number(:mood_rating, greater_than_or_equal_to: 1, less_than_or_equal_to: 10)
  end

  defp validate_duration_by_activity(changeset) do
    activity_type = get_field(changeset, :activity_type)
    duration = get_field(changeset, :duration)

    case activity_type do
      "meditation" ->
        if is_nil(duration) or duration <= 0 do
          add_error(changeset, :duration, "is required for meditation and must be greater than 0")
        else
          changeset
        end

      type when type in ["smoking", "mood-check"] ->
        if not is_nil(duration) do
          add_error(changeset, :duration, "should not be provided for smoking or mood-check")
        else
          changeset
        end

      _ ->
        changeset
    end
  end
end
