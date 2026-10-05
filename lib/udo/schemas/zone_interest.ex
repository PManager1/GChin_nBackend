defmodule Udo.ZoneInterest do
  @moduledoc """
  A waitlist entry: someone who asked to be notified when we launch near an
  address outside the service area. See Udo.ZoneInterests.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @email_regex ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/
  @valid_reasons ~w(out_of_zone paused)

  schema "zone_interests" do
    field :user_id, :binary_id
    field :email, :string
    field :phone, :string
    field :address, :string
    field :area_key, :string
    field :city, :string
    field :zip_code, :string
    field :latitude, :float
    field :longitude, :float
    field :reason, :string, default: "out_of_zone"

    # One "email or phone" field in the UI, split into email/phone here
    field :contact, :string, virtual: true

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :user_id,
      :contact,
      :address,
      :city,
      :zip_code,
      :latitude,
      :longitude,
      :reason
    ])
    |> validate_required([:user_id, :contact])
    |> validate_inclusion(:reason, @valid_reasons)
    |> put_contact()
    |> put_area_key()
    |> validate_required([:area_key], message: "needs a city, zip or location")
    |> unique_constraint([:user_id, :area_key])
  end

  @doc "Classifies free text as `{:email, value}`, `{:phone, digits}` or `:invalid`."
  @spec parse_contact(String.t() | nil) :: {:email, String.t()} | {:phone, String.t()} | :invalid
  def parse_contact(value) when is_binary(value) do
    value = String.trim(value)
    digits = String.replace(value, ~r/[^\d+]/, "")

    cond do
      Regex.match?(@email_regex, value) ->
        {:email, String.downcase(value)}

      Regex.match?(~r/^[\d\s().+-]+$/, value) and
          String.length(String.replace(digits, "+", "")) >= 10 ->
        {:phone, digits}

      true ->
        :invalid
    end
  end

  def parse_contact(_value), do: :invalid

  def valid_contact?(value), do: parse_contact(value) != :invalid

  @doc """
  Dedupe key for an area: city when known, else zip, else coordinates rounded to
  about 1 km. Nil only when none of those are present.
  """
  @spec area_key(map()) :: String.t() | nil
  def area_key(%{} = place) do
    city = place |> fetch(:city) |> blank_to_nil()
    zip = place |> fetch(:zip_code, :zip) |> blank_to_nil()
    lat = fetch(place, :latitude, :lat)
    lng = fetch(place, :longitude, :lng)

    cond do
      city ->
        "city:" <> String.downcase(String.trim(city))

      zip ->
        "zip:" <> String.trim(zip)

      is_number(lat) and is_number(lng) ->
        "pt:#{Float.round(lat * 1.0, 2)},#{Float.round(lng * 1.0, 2)}"

      true ->
        nil
    end
  end

  defp put_contact(changeset) do
    case parse_contact(get_change(changeset, :contact)) do
      {:email, email} ->
        changeset |> put_change(:email, email) |> put_change(:phone, nil)

      {:phone, phone} ->
        changeset |> put_change(:phone, phone) |> put_change(:email, nil)

      :invalid ->
        if get_change(changeset, :contact),
          do: add_error(changeset, :contact, "must be an email or phone number"),
          else: changeset
    end
  end

  defp put_area_key(changeset) do
    key =
      area_key(%{
        city: get_field(changeset, :city),
        zip_code: get_field(changeset, :zip_code),
        latitude: get_field(changeset, :latitude),
        longitude: get_field(changeset, :longitude)
      })

    put_change(changeset, :area_key, key)
  end

  defp fetch(map, key, alt \\ nil) do
    Map.get(map, key) || Map.get(map, to_string(key)) ||
      (alt && (Map.get(map, alt) || Map.get(map, to_string(alt))))
  end

  defp blank_to_nil(value) when is_binary(value),
    do: if(String.trim(value) == "", do: nil, else: value)

  defp blank_to_nil(_), do: nil
end
