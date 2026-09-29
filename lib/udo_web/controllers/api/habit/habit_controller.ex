defmodule UdoWeb.Api.HabitController do
  use UdoWeb, :controller

  alias Udo.Habits

  # def index(conn, params) do
  #   user = conn.assigns[:current_user]
  #   habits = Habits.list_user_habits(user.id, params)

  #   json(conn, %{data: habits})
  # end

  def index(conn, params) do
    user = conn.assigns[:current_user]
    habits = Habits.list_user_habits(user.id, params)
    render(conn, :index, habits: habits)
  end

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    user = conn.assigns[:current_user]

    case Habits.create_habit(user.id, params) do
      {:ok, habit} ->
        conn |> put_status(:created) |> render(:show, habit: habit)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Validation failed", details: translate_errors(changeset)})
    end
  end

  def show_chart(conn, params) do
    user = conn.assigns[:current_user]
    now = DateTime.utc_now()

    start_date = parse_datetime(params["start_date"]) || DateTime.add(now, -30, :day)
    end_date = parse_datetime(params["end_date"]) || now

    chart_data = Habits.get_chart_data(user.id, start_date, end_date)
    json(conn, %{data: chart_data})
  end

  def update(conn, %{"id" => id} = params) do
    user = conn.assigns[:current_user]

    case Habits.update_habit(user.id, id, params) do
      {:ok, habit} ->
        render(conn, :show, habit: habit)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Habit record not found"})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Validation failed", details: translate_errors(changeset)})
    end
  end

  def delete(conn, %{"id" => id}) do
    user = conn.assigns[:current_user]

    case Habits.delete_habit(user.id, id) do
      {:ok, _habit} ->
        json(conn, %{message: "Habit deleted successfully"})

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Habit record not found"})
    end
  end

  defp parse_datetime(nil), do: nil
  defp parse_datetime(""), do: nil
  defp parse_datetime(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        to_string(Map.get(opts, String.to_existing_atom(key), key))
      end)
    end)
  end
end
