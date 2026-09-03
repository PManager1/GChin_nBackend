defmodule Udo.AvailabilityAPI do
  @moduledoc """
  Database operations for user delivery availability.

  Uses Ecto with `Udo.Repo` to talk directly to PostgreSQL.
  Supports upserts via the unique index on (user_id, date, slot_id).
  """

  import Ecto.Query
  alias Udo.Availability
  alias Udo.Repo

  @doc """
  Saves a batch of availability items for a user, upserting on conflict.

  Deletes any existing availability for this user on the given dates first,
  then inserts the new items. This ensures re-saving replaces old data
  rather than accumulating duplicates.
  """
  @spec save_availability(binary(), [map()]) ::
          {:ok, integer()} | {:error, term()}
  def save_availability(user_id, items) when is_binary(user_id) and is_list(items) do
    Repo.transaction(fn ->
      # Delete existing availability for this user on the affected dates
      today = Date.utc_today()

      Repo.delete_all(
        from a in Availability,
          where: a.user_id == ^user_id and a.date >= ^today
      )

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # Map items into plain attribute maps for insert_all
      rows =
        Enum.map(items, fn item ->
          date_val = item["date"] || item[:date]

          # Ensure date is parsed into a Date struct if it's currently a string
          parsed_date =
            case date_val do
              %Date{} = d -> d
              str when is_binary(str) -> Date.from_iso8601!(str)
            end

          %{
            user_id: user_id,
            date: parsed_date,
            slot_id: item["slotId"] || item[:slot_id],
            start_time: item["startTime"] || item[:start_time],
            end_time: item["endTime"] || item[:end_time],
            max_capacity: item["maxCapacity"] || item[:max_capacity] || 1,
            inserted_at: now,
            updated_at: now
          }
        end)

      Repo.insert_all(Availability, rows,
        on_conflict: :replace_all,
        conflict_target: [:user_id, :date, :slot_id]
      )
    end)
  end

  @doc """
  Fetches all availability records for a user.
  """
  @spec fetch_availability(binary()) :: [Availability.t()] | []
  def fetch_availability(user_id) when is_binary(user_id) do
    Availability
    |> where([a], a.user_id == ^user_id)
    |> order_by([a], asc: :date, asc: :start_time)
    |> Repo.all()
  end

  @doc """
  Returns all distinct future dates from the entire pro_availabilities table,
  regardless of which provider owns the availability.
  """
  @spec list_available_dates() :: [Date.t()]
  def list_available_dates do
    today = Date.utc_today()

    Availability
    |> where([a], a.date >= ^today)
    |> distinct([a], a.date)
    |> order_by([a], asc: a.date)
    |> select([a], a.date)
    |> Repo.all()
  end

  @doc """
  Returns all availability slots for a specific date across all providers,
  ordered by start_time.
  """
  @spec get_slots_for_date(Date.t()) :: [Availability.t()]
  def get_slots_for_date(date) when is_struct(date, Date) do
    Availability
    |> where([a], a.date == ^date)
    |> order_by([a], asc: :start_time)
    |> Repo.all()
  end
end
