defmodule Udo.ZoneInterests do
  @moduledoc """
  Waitlist for areas we don't serve yet. Entries come from the address modal
  when a picked address is outside the active polygons (or service is paused).
  The contact is only used to tell the person when we launch near them.
  """
  import Ecto.Query, warn: false

  alias Udo.{Repo, ZoneInterest}

  @insert_fields ~w(user_id email phone address area_key city zip_code latitude longitude reason)a

  @doc """
  Adds the user to the waitlist for an area. Safe against double clicks and races:
  a second entry for the same user and area is a no-op that returns `{:ok, :already}`.
  """
  @spec join(Ecto.UUID.t(), map()) :: {:ok, :joined | :already} | {:error, Ecto.Changeset.t()}
  def join(user_id, attrs) do
    changeset =
      ZoneInterest.changeset(%ZoneInterest{}, Map.put(stringify(attrs), "user_id", user_id))

    # insert_all reports how many rows were written, so a conflict is unambiguous.
    # (Repo.insert with on_conflict: :nothing can't tell us: the binary_id is
    # generated client-side, so the returned struct has an id either way.)
    with {:ok, entry} <- Ecto.Changeset.apply_action(changeset, :insert) do
      now = DateTime.utc_now(:second)

      row =
        entry
        |> Map.take(@insert_fields)
        |> Map.merge(%{id: Ecto.UUID.generate(), inserted_at: now, updated_at: now})

      case Repo.insert_all(ZoneInterest, [row],
             on_conflict: :nothing,
             conflict_target: [:user_id, :area_key]
           ) do
        {1, _} -> {:ok, :joined}
        {0, _} -> {:ok, :already}
      end
    end
  end

  @doc "True when the user is already on the list for this place's area."
  @spec on_list?(Ecto.UUID.t() | nil, map()) :: boolean()
  def on_list?(nil, _place), do: false

  def on_list?(user_id, place) do
    case ZoneInterest.area_key(place) do
      nil ->
        false

      key ->
        Repo.exists?(from z in ZoneInterest, where: z.user_id == ^user_id and z.area_key == ^key)
    end
  end

  @doc "Every waitlist entry, newest first (admin /admin/zone-interests)."
  @spec list_all() :: [ZoneInterest.t()]
  def list_all do
    Repo.all(from z in ZoneInterest, order_by: [desc: z.inserted_at])
  end

  @doc "The contact we already have on file, email first."
  def default_contact(%{email: email}) when is_binary(email) and email != "", do: email
  def default_contact(%{phone: phone}) when is_binary(phone) and phone != "", do: phone
  def default_contact(_user), do: nil

  defp stringify(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
end
