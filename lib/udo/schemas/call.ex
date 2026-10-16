defmodule Udo.Call do
  @moduledoc """
  One restaurant Jay is calling (see Udo.Calls and /a/calls). One row per restaurant:
  each call updates it and adds to `comments` (newest first, never overwritten).
  To add a status or tag, add one line to @statuses or @tags.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [
    {"new", "New"},
    {"no_answer", "No answer"},
    {"left_voicemail", "Left voicemail"},
    {"follow_up", "Call back"},
    {"interested", "Interested"},
    {"not_interested", "Not interested"},
    {"signed_up", "Signed up"},
    {"wrong_number", "Wrong number"},
    {"do_not_call", "Do not call"}
  ]
  # Done with this restaurant (still listed on /a/calls; only delete hides a row).
  @closed_statuses ~w(not_interested wrong_number do_not_call)
  # These clear the follow-up date: nothing left to call back about.
  @no_follow_up_statuses @closed_statuses ++ ["signed_up"]

  @tags [
    {"owner_spoke", "Owner spoke"},
    {"manager_spoke", "Manager spoke"},
    {"uses_doordash", "Uses DoorDash"},
    {"uses_ubereats", "Uses Uber Eats"},
    {"uses_grubhub", "Uses Grubhub"},
    {"send_info_text", "Send info by text"},
    {"visit_in_person", "Visit in person"},
    {"hot_lead", "Hot lead"}
  ]

  @priorities ~w(high medium low)

  schema "calls" do
    field :restaurant_name, :string
    field :contact_name, :string
    field :phone, :string
    field :city, :string
    field :state, :string
    field :zip, :string
    field :status, :string, default: "new"
    field :priority, :string, default: "medium"
    field :tags, {:array, :string}, default: []
    field :follow_up_at, :utc_datetime_usec
    field :last_called_at, :utc_datetime_usec
    field :call_count, :integer, default: 0
    field :comments, {:array, :map}, default: []
    field :brand_id, :string
    field :lead_id, :binary_id
    field :deleted_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  def statuses, do: @statuses
  def status_keys, do: Enum.map(@statuses, &elem(&1, 0))
  def no_follow_up_statuses, do: @no_follow_up_statuses
  def tags, do: @tags
  def tag_keys, do: Enum.map(@tags, &elem(&1, 0))
  def priorities, do: @priorities

  def status_label(key), do: label(@statuses, key)
  def tag_label(key), do: label(@tags, key)

  defp label(list, key), do: Enum.find_value(list, key, fn {k, l} -> k == key && l end)

  @fields ~w(restaurant_name contact_name phone city state zip status priority tags follow_up_at brand_id lead_id)a

  @doc """
  Fields Jay (or the API) can set. The phone is cleaned to 10 digits (Udo.Leads.phone_digits/1).
  "Call back" needs a follow-up date; closed statuses and "Signed up" clear it.
  """
  def changeset(call, attrs) do
    call
    |> cast(attrs, @fields, empty_values: [nil, ""])
    |> update_change(:restaurant_name, &String.trim/1)
    |> update_change(:state, &String.upcase/1)
    |> clean_phone(attrs)
    |> update_change(:tags, &Enum.uniq/1)
    |> validate_required([:restaurant_name, :status, :priority])
    |> validate_length(:restaurant_name, max: 120)
    |> validate_length(:contact_name, max: 80)
    |> validate_length(:city, max: 80)
    |> validate_length(:state, is: 2)
    |> validate_length(:zip, max: 10)
    |> validate_inclusion(:status, status_keys())
    |> validate_inclusion(:priority, @priorities)
    |> validate_subset(:tags, tag_keys())
    |> clear_follow_up()
    |> validate_follow_up()
    |> check_constraint(:follow_up_at,
      name: :calls_follow_up_needs_date,
      message: "is needed for Call back"
    )
    |> foreign_key_constraint(:brand_id)
    |> foreign_key_constraint(:lead_id)
  end

  # Anything with 10 US digits (a leading 1 or +1 is fine) is kept as digits; else an error.
  defp clean_phone(cs, attrs) do
    raw = attrs[:phone] || attrs["phone"]

    cond do
      not changed?(cs, :phone) -> cs
      raw in [nil, ""] -> put_change(cs, :phone, nil)
      digits = Udo.Leads.phone_digits(raw) -> put_change(cs, :phone, digits)
      true -> add_error(cs, :phone, "must be a 10-digit US number")
    end
  end

  defp clear_follow_up(cs) do
    if get_field(cs, :status) in @no_follow_up_statuses,
      do: put_change(cs, :follow_up_at, nil),
      else: cs
  end

  defp validate_follow_up(cs) do
    if get_field(cs, :status) == "follow_up" and is_nil(get_field(cs, :follow_up_at)),
      do: add_error(cs, :follow_up_at, "is needed for Call back"),
      else: cs
  end
end
