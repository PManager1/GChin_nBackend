defmodule UdoWeb.Api.HabitJSON do
  def index(%{habits: habits}) do
    %{data: for(habit <- habits, do: data(habit))}
  end

  def show(%{habit: habit}) do
    %{data: data(habit)}
  end

  defp data(habit) do
    %{
      id: habit.id,
      activity_type: habit.activity_type,
      timestamp: habit.timestamp,
      duration: habit.duration,
      notes: habit.notes,
      mood_rating: habit.mood_rating,
      inserted_at: habit.inserted_at,
      updated_at: habit.updated_at
    }
  end
end
