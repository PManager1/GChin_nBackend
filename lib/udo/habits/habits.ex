defmodule Udo.Habits do
  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Habits.Habit

  def list_user_habits(user_id, params \\ %{}) do
    Habit
    |> where([h], h.user_id == ^user_id)
    |> filter_by_activity_type(params["activity_type"])
    |> filter_by_search(params["search"])
    |> filter_by_date_range(params["start_date"], params["end_date"])
    |> order_by([h], desc: h.timestamp)
    |> Repo.all()
  end

  def get_chart_data(user_id, start_date, end_date) do
    habits =
      Habit
      |> where([h], h.user_id == ^user_id)
      |> where([h], h.timestamp >= ^start_date and h.timestamp <= ^end_date)
      |> order_by([h], asc: h.timestamp)
      |> Repo.all()

    daily_map =
      Enum.group_by(habits, fn habit ->
        DateTime.to_date(habit.timestamp) |> Date.to_iso8601()
      end)

    sorted_daily_data =
      daily_map
      |> Enum.map(fn {date_str, day_habits} ->
        meditation_habits = Enum.filter(day_habits, &(&1.activity_type == "meditation"))
        smoking_count = Enum.count(day_habits, &(&1.activity_type == "smoking"))

        meditation_count = Enum.count(meditation_habits)
        meditation_total_minutes = Enum.reduce(meditation_habits, 0, fn h, acc -> acc + (h.duration || 0) end)

        %{
          date: date_str,
          meditation_count: meditation_count,
          meditation_total_minutes: meditation_total_minutes,
          smoking_count: smoking_count,
          activities: day_habits
        }
      end)
      |> Enum.sort_by(& &1.date)

    %{
      daily_data: sorted_daily_data,
      start_date: Date.to_iso8601(DateTime.to_date(start_date)),
      end_date: Date.to_iso8601(DateTime.to_date(end_date))
    }
  end

  def create_habit(user_id, attrs) do
    %Habit{}
    |> Habit.changeset(Map.put(attrs, "user_id", user_id))
    |> Repo.insert()
  end

  def update_habit(user_id, habit_id, attrs) do
    case Repo.get_by(Habit, id: habit_id, user_id: user_id) do
      nil -> {:error, :not_found}
      habit ->
        habit
        |> Habit.changeset(Map.delete(attrs, "user_id"))
        |> Repo.update()
    end
  end

  def delete_habit(user_id, habit_id) do
    case Repo.get_by(Habit, id: habit_id, user_id: user_id) do
      nil -> {:error, :not_found}
      habit -> Repo.delete(habit)
    end
  end

  # --- Private Helpers ---

  defp filter_by_activity_type(query, nil), do: query
  defp filter_by_activity_type(query, ""), do: query
  defp filter_by_activity_type(query, type), do: where(query, [h], h.activity_type == ^type)

  defp filter_by_search(query, nil), do: query
  defp filter_by_search(query, ""), do: query
  defp filter_by_search(query, term) do
    pattern = "%#{term}%"
    where(query, [h], ilike(h.activity_type, ^pattern) or ilike(h.notes, ^pattern))
  end

  defp filter_by_date_range(query, start_str, end_str) do
    query
    |> filter_start_date(start_str)
    |> filter_end_date(end_str)
  end

  defp filter_start_date(query, nil), do: query
  defp filter_start_date(query, ""), do: query
  defp filter_start_date(query, date_str) do
    case DateTime.from_iso8601(date_str) do
      {:ok, dt, _} -> where(query, [h], h.timestamp >= ^dt)
      _ -> query
    end
  end

  defp filter_end_date(query, nil), do: query
  defp filter_end_date(query, ""), do: query
  defp filter_end_date(query, date_str) do
    case DateTime.from_iso8601(date_str) do
      {:ok, dt, _} -> where(query, [h], h.timestamp <= ^dt)
      _ -> query
    end
  end
end
