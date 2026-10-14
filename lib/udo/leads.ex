defmodule Udo.Leads do
  @moduledoc """
  Leads: people who asked us to get in touch. One table for every source (see Udo.Lead).

  Talk to Jay (`request_call/1`, the floating widget, `POST /api/v1/talk-to-jay`):
  validate → limits → save the lead → answer right away → text the admin phone
  (Udo.SiteVariables) in the background, with one retry. `data.text` ends as
  "sent" or "failed", so /a/leads can flag a missed text.

  Request a restaurant (`request_restaurant/1`, the home page form): a customer asks for a
  restaurant to join. Saved with source "restaurant_request"; `name` is the restaurant,
  `data` has its zip and a match key, so `top_restaurant_requests/1` can count them. No text.

  Store claim (`claim_store/1`, /claimstore): an owner or manager claims their restaurant.
  Saved with source "store_claim"; `name` is the person, `data` has the business, address,
  role, referral code, the merchant terms version agreed to and when (`terms_version`,
  `terms_agreed_at`, ISO 8601 UTC) and, when a Google suggestion was picked, its map point.
  No text (the page also emails it).

  Founding seat (`claim_seat/1`, /owner): an owner in an open area (`open_zip?/1`) claims a
  seat. Saved with source "seat_claim"; `data` has the restaurant, zip, menu link and a new
  invite code (`ref_code`) for /claimstore?ref=CODE. Texts the admin like Talk to Jay.

  Owner waitlist (`join_waitlist/1`, /owner): an owner anywhere else in the world. Saved with
  source "owner_waitlist"; `name` is the city, plus the email. No text.

  Driver invite (`driver_ref/1`, /drive after a card scan at /d/CODE): a driver leaves a name and
  phone. Saved with source "driver_ref", kind "driver"; `data` has the restaurant code, its name,
  and the texts consent (`consent`, `consent_at`, ISO 8601 UTC). No text. Linked to the restaurant
  later, when the person becomes a driver (Udo.Referrals.attach_driver_ref/1).

  Spam / cost limits live in memory (ETS table, created at boot), so a restart
  resets them and each server counts on its own:
    * same phone: one request per 10 minutes (a repeat is answered OK, nothing saved)
    * same IP: 3 requests per 10 minutes
    * everyone: 30 requests per hour; the first time it's hit, one alert text to the admin
    * restaurant requests: 3 per IP per 10 minutes (counted apart from Talk to Jay)
    * store claims: 3 per IP per 10 minutes (counted apart from the others)
    * seat claims, owner waitlist and driver invites: 3 per IP per 10 minutes each

  Never logs names, phone numbers or `data`.
  """
  import Ecto.Query, warn: false
  require Logger

  alias Udo.{Lead, Repo, SiteVariables}
  alias Udo.Auth.SnsClient

  @limits :talk_to_jay_limits
  @phone_window_ms 10 * 60_000
  @ip_window_ms 10 * 60_000
  @ip_max 3
  @hour_ms 60 * 60_000
  @hour_cap 30
  @page_max 100

  @doc "Creates the in-memory limits table. Called once from Udo.Application."
  def init_limits do
    if :ets.whereis(@limits) == :undefined,
      do: :ets.new(@limits, [:named_table, :public, :set, write_concurrency: true])

    :ok
  end

  @doc false
  # Tests: forget all limits.
  def reset_limits, do: :ets.delete_all_objects(@limits)

  # ── Talk to Jay ──

  @doc """
  A call-back request from the Talk to Jay widget. `attrs`: `name`, `phone`, `page`,
  `kind`, `ip`. Returns `{:ok, lead}`, `{:ok, :repeat}` (same phone within 10 minutes:
  already received), `{:error, :invalid, message}`, or `{:error, :limited | :capped | :unavailable}`.
  The text to the admin is sent after this returns.
  """
  def request_call(attrs) do
    with {:ok, fields} <- validate(attrs),
         admin_phone when admin_phone not in [nil, ""] <- SiteVariables.admin_phone() do
      limit_and_save(fields, attrs[:ip], admin_phone)
    else
      {:error, :invalid, _message} = error -> error
      _no_admin_phone -> {:error, :unavailable}
    end
  end

  defp limit_and_save(fields, ip, admin_phone) do
    now = now_ms()
    cleanup(now)

    cond do
      not claim_phone(fields.phone, now) ->
        Logger.info("[leads] talk_to_jay repeat")
        {:ok, :repeat}

      hit_ip(ip) == :limited ->
        release_phone(fields.phone)
        Logger.info("[leads] talk_to_jay limited")
        {:error, :limited}

      over_hour_cap?(now) ->
        release_phone(fields.phone)
        Logger.warning("[leads] talk_to_jay capped")
        alert_cap_once(admin_phone, now)
        {:error, :capped}

      true ->
        save_and_text(fields, admin_phone)
    end
  end

  defp save_and_text(fields, admin_phone) do
    attrs =
      fields
      |> Map.take([:name, :phone, :kind])
      |> Map.merge(%{source: "talk_to_jay", data: %{"page" => fields.page, "text" => "pending"}})

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] talk_to_jay saved")

        Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> text_admin(lead, admin_phone) end)

        {:ok, lead}

      {:error, _changeset} ->
        release_phone(fields.phone)
        Logger.error("[leads] talk_to_jay save failed")
        {:error, :unavailable}
    end
  end

  @doc false
  # Sends the call-back text (one retry), then marks the lead "sent" or "failed".
  def text_admin(lead, admin_phone) do
    message = call_back_text(lead)

    result =
      with {:error, _} <- SnsClient.publish(admin_phone, message) do
        Process.sleep(Application.get_env(:udo, :leads_retry_ms, 5_000))
        SnsClient.publish(admin_phone, message)
      end

    status = if result == :ok, do: "sent", else: "failed"
    Logger.info("[leads] talk_to_jay text #{status}")
    set_text_status(lead.id, status)
  end

  defp call_back_text(lead) do
    restaurant = if r = lead.data["restaurant"], do: " (#{r})", else: ""

    "#{Udo.SiteVariables.company_name()}: Call lead NOW: #{lead.name}#{restaurant}, #{format_phone(lead.phone)}. From #{lead.data["page"]}. " <>
      "Leads: #{leads_url()}"
  end

  defp leads_url, do: UdoWeb.Endpoint.url() <> "/a/leads"

  # One update that only touches data.text, so other data keys stay.
  defp set_text_status(id, status) do
    from(l in Lead,
      where: l.id == ^id,
      update: [
        set: [
          data: fragment("jsonb_set(?, '{text}', to_jsonb(?::text))", l.data, ^status),
          updated_at: ^DateTime.utc_now()
        ]
      ]
    )
    |> Repo.update_all([])

    :ok
  end

  # ── Request a restaurant ──

  @doc """
  A customer asks for a restaurant to join. `attrs`: `restaurant`, `zip`, `contact`
  (phone or email, optional), `ip`. Returns `{:ok, lead}`, `{:error, :invalid, message}`,
  `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def request_restaurant(attrs) do
    with {:ok, fields} <- validate_request(attrs),
         :ok <- hit_ip(attrs[:ip], :restaurant_request) do
      save_request(fields)
    else
      :limited ->
        Logger.info("[leads] restaurant_request limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp validate_request(attrs) do
    restaurant = clean_name(attrs[:restaurant])
    zip = attrs[:zip] |> to_string() |> String.trim()
    contact = attrs[:contact] |> to_string() |> String.trim()

    cond do
      restaurant == "" ->
        {:error, :invalid, "Add the restaurant's name."}

      not Regex.match?(~r/^\d{5}$/, zip) ->
        {:error, :invalid, "Enter a 5-digit zip code."}

      contact == "" ->
        {:ok, %{restaurant: restaurant, zip: zip, phone: nil, email: nil}}

      String.contains?(contact, "@") and String.length(contact) <= 160 and
          Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, contact) ->
        {:ok, %{restaurant: restaurant, zip: zip, phone: nil, email: contact}}

      phone = phone_digits(contact) ->
        {:ok, %{restaurant: restaurant, zip: zip, phone: phone, email: nil}}

      true ->
        {:error, :invalid, "Enter a 10-digit phone number or an email."}
    end
  end

  defp save_request(fields) do
    attrs = %{
      source: "restaurant_request",
      kind: "customer",
      name: fields.restaurant,
      phone: fields.phone,
      email: fields.email,
      data: %{
        "zip" => fields.zip,
        "restaurant_key" => restaurant_key(fields.restaurant),
        "page" => "/"
      }
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] restaurant_request saved")
        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] restaurant_request save failed")
        {:error, :unavailable}
    end
  end

  @doc """
  Match key for counting requests: lowercase, no punctuation, single spaces, no leading
  "the". "The Ben's  Pho!" → "bens pho".
  """
  def restaurant_key(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/['’`]/u, "")
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
    |> String.replace(~r/^the /u, "")
  end

  @doc """
  Most-asked restaurants, for /a/leads: `[%{name, zip, count}]`, grouped by match key and
  zip, most requests first. `name` is the newest spelling.
  """
  def top_restaurant_requests(limit \\ 10) do
    from(l in Lead,
      where: l.source == "restaurant_request",
      group_by: [fragment("?->>'restaurant_key'", l.data), fragment("?->>'zip'", l.data)],
      order_by: [desc: count(l.id), desc: max(l.inserted_at)],
      limit: ^limit,
      select: %{
        name: fragment("(array_agg(? ORDER BY ? DESC))[1]", l.name, l.inserted_at),
        zip: fragment("?->>'zip'", l.data),
        count: count(l.id)
      }
    )
    |> Repo.all()
  end

  # ── Store claim ──

  @doc """
  A restaurant owner or manager claims their business on /claimstore. The page checks the
  fields first; this cleans and saves them. `attrs`: `name`, `phone`, `email`, `business`,
  `address`, `role`, `ref`, `place` (picked Google suggestion or nil), `ip`.
  Returns `{:ok, lead}`, `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def claim_store(attrs) do
    case hit_ip(attrs[:ip], :store_claim) do
      :ok ->
        save_claim(attrs)

      :limited ->
        Logger.info("[leads] store_claim limited")
        {:error, :limited}
    end
  end

  defp save_claim(attrs) do
    place = attrs[:place] || %{}

    data =
      %{
        "business" => clip(attrs[:business], 120),
        "address" => clip(attrs[:address], 250),
        "role" => clip(attrs[:role], 20),
        "ref" => clip(attrs[:ref], 30),
        "terms_version" => clip(attrs[:terms_version], 10),
        "terms_agreed_at" =>
          attrs[:terms_agreed_at] && DateTime.to_iso8601(attrs[:terms_agreed_at]),
        "page" => "/claimstore",
        "lat" => place[:lat],
        "lng" => place[:lng],
        "city" => place[:city] && clip(place[:city], 80),
        "zip" => place[:zip] && clip(place[:zip], 10),
        "place_id" => place[:place_id] && clip(place[:place_id], 300)
      }
      |> Map.reject(fn {_k, v} -> v in [nil, ""] end)

    attrs = %{
      source: "store_claim",
      kind: "restaurant",
      name: clean_name(attrs[:name]),
      phone: phone_digits(attrs[:phone]),
      email: clip(attrs[:email], 160),
      data: data
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] store_claim saved")
        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] store_claim save failed")
        {:error, :unavailable}
    end
  end

  # ── Founding seat claim (/owner) ──

  # Zip prefixes where founding seats are open: DC (200–205), nearby Maryland (206–209),
  # nearby Virginia (220–223). Add a prefix here when a new area opens.
  @open_zip_prefixes ~w(200 201 202 203 204 205 206 207 208 209 220 221 222 223)

  def open_zip_prefixes, do: @open_zip_prefixes

  @doc "True for a 5-digit zip in an area where founding seats are open."
  def open_zip?(zip) do
    zip = zip |> to_string() |> String.trim()
    Regex.match?(~r/^\d{5}$/, zip) and String.slice(zip, 0, 3) in @open_zip_prefixes
  end

  @doc """
  A restaurant owner claims a founding seat on /owner. `attrs`: `name`, `phone`, `restaurant`,
  `zip` (must be open, see `open_zip?/1`), `menu_url` (optional), `ip`. Saved with source
  "seat_claim" and a new invite code (`data.ref_code`, from Udo.Referrals) the owner can share
  as /claimstore?ref=CODE. Texts the admin like Talk to Jay. Returns `{:ok, %{lead, ref_code}}`,
  `{:error, :invalid, message}`, `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def claim_seat(attrs) do
    with {:ok, fields} <- validate_seat(attrs),
         :ok <- hit_ip(attrs[:ip], :seat_claim) do
      save_seat(fields)
    else
      :limited ->
        Logger.info("[leads] seat_claim limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp validate_seat(attrs) do
    name = clean_name(attrs[:name])
    restaurant = clean_name(attrs[:restaurant])
    phone = phone_digits(attrs[:phone])
    zip = attrs[:zip] |> to_string() |> String.trim()
    menu_url = attrs[:menu_url] |> to_string() |> String.trim()

    cond do
      name == "" -> {:error, :invalid, "Please add your name."}
      restaurant == "" -> {:error, :invalid, "Add your restaurant's name."}
      is_nil(phone) -> {:error, :invalid, "Please enter a 10-digit phone number."}
      not Regex.match?(~r/^\d{5}$/, zip) -> {:error, :invalid, "Enter a 5-digit zip code."}
      not open_zip?(zip) -> {:error, :invalid, "Founding seats aren't open in #{zip} yet."}
      menu_url != "" and not Regex.match?(~r/^https?:\/\/\S+$/i, menu_url) ->
        {:error, :invalid, "The menu link should start with https://"}
      String.length(menu_url) > 300 -> {:error, :invalid, "The menu link is too long."}
      true -> {:ok, %{name: name, restaurant: restaurant, phone: phone, zip: zip, menu_url: menu_url}}
    end
  end

  defp save_seat(fields) do
    ref_code = Udo.Referrals.generate_code()

    attrs = %{
      source: "seat_claim",
      kind: "restaurant",
      name: fields.name,
      phone: fields.phone,
      data:
        %{
          "restaurant" => fields.restaurant,
          "zip" => fields.zip,
          "menu_url" => fields.menu_url,
          "ref_code" => ref_code,
          "page" => "/owner",
          "text" => "pending"
        }
        |> Map.reject(fn {_k, v} -> v == "" end)
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] seat_claim saved")

        case SiteVariables.admin_phone() do
          phone when phone in [nil, ""] -> set_text_status(lead.id, "failed")
          admin_phone -> Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> text_admin(lead, admin_phone) end)
        end

        {:ok, %{lead: lead, ref_code: ref_code}}

      {:error, _changeset} ->
        Logger.error("[leads] seat_claim save failed")
        {:error, :unavailable}
    end
  end

  # ── Owner waitlist (/owner, areas not open yet) ──

  @doc """
  An owner outside the open areas joins the waitlist. Works for any country: `email`, `city`
  (free text, "Toronto" or "London, UK"), `zip` (optional, whatever they typed), `ip`.
  Saved with source "owner_waitlist", `name` = the city. No text. Returns `{:ok, lead}`,
  `{:error, :invalid, message}`, `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def join_waitlist(attrs) do
    with {:ok, fields} <- validate_waitlist(attrs),
         :ok <- hit_ip(attrs[:ip], :owner_waitlist) do
      save_waitlist(fields)
    else
      :limited ->
        Logger.info("[leads] owner_waitlist limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp validate_waitlist(attrs) do
    email = attrs[:email] |> to_string() |> String.trim()
    city = attrs[:city] |> clean_name() |> String.slice(0, 80)
    zip = attrs[:zip] |> clean_name() |> String.slice(0, 12)

    cond do
      not (String.length(email) <= 160 and Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, email)) ->
        {:error, :invalid, "Enter a valid email."}

      city == "" ->
        {:error, :invalid, "Add your city."}

      true ->
        {:ok, %{email: email, city: city, zip: zip}}
    end
  end

  defp save_waitlist(fields) do
    attrs = %{
      source: "owner_waitlist",
      kind: "restaurant",
      name: fields.city,
      email: fields.email,
      data:
        %{"city" => fields.city, "zip" => fields.zip, "page" => "/owner"}
        |> Map.reject(fn {_k, v} -> v == "" end)
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] owner_waitlist saved")
        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] owner_waitlist save failed")
        {:error, :unavailable}
    end
  end

  # ── Driver invite (/drive) ──

  @doc """
  A driver who scanned a restaurant's card leaves their name and phone. `attrs`: `name`,
  `phone`, `code` (the restaurant's, may be empty), `ip`. Continuing means agreeing to texts,
  so the agreement and its time are saved. Returns `{:ok, lead}`, `{:error, :invalid, message}`,
  `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def driver_ref(attrs) do
    with {:ok, fields} <- validate_driver_ref(attrs),
         :ok <- hit_ip(attrs[:ip], :driver_ref) do
      save_driver_ref(fields)
    else
      :limited ->
        Logger.info("[leads] driver_ref limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp validate_driver_ref(attrs) do
    name = clean_name(attrs[:name])
    phone = phone_digits(attrs[:phone])
    code = attrs[:code] |> to_string() |> String.trim() |> String.upcase() |> String.slice(0, 30)

    cond do
      name == "" -> {:error, :invalid, "Please add your first name."}
      is_nil(phone) -> {:error, :invalid, "Please enter a 10-digit mobile number."}
      true -> {:ok, %{name: name, phone: phone, code: code}}
    end
  end

  defp save_driver_ref(fields) do
    attrs = %{
      source: "driver_ref",
      kind: "driver",
      name: fields.name,
      phone: fields.phone,
      data:
        %{
          "ref_code" => fields.code,
          "restaurant" => Udo.Referrals.restaurant_for_code(fields.code) || "",
          "page" => "/drive",
          "consent" => true,
          "consent_at" => DateTime.utc_now() |> DateTime.to_iso8601()
        }
        |> Map.reject(fn {_k, v} -> v == "" end)
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] driver_ref saved")
        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] driver_ref save failed")
        {:error, :unavailable}
    end
  end

  defp clip(value, max), do: value |> to_string() |> String.trim() |> String.slice(0, max)

  # ── Validation ──

  defp validate(attrs) do
    name = clean_name(attrs[:name])
    phone = phone_digits(attrs[:phone])

    cond do
      name == "" ->
        {:error, :invalid, "Please add your name."}

      is_nil(phone) ->
        {:error, :invalid, "Please enter a 10-digit phone number."}

      true ->
        {:ok,
         %{
           name: name,
           phone: phone,
           page: clean_page(attrs[:page]),
           kind: clean_kind(attrs[:kind])
         }}
    end
  end

  @doc "The name as it goes into the text: no line breaks, no links, single spaces, 60 max."
  def clean_name(name) do
    name
    |> to_string()
    |> String.replace(~r/(https?:\/\/|www\.)\S*/iu, " ")
    |> String.replace(~r/[[:cntrl:]]/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, 60)
    |> String.trim()
  end

  @doc "10 US digits (a leading 1 is dropped, so E.164 +1... works too), else nil."
  def phone_digits(phone) do
    case String.replace(to_string(phone), ~r/\D/, "") do
      <<"1", rest::binary-size(10)>> -> rest
      <<digits::binary-size(10)>> -> digits
      _ -> nil
    end
  end

  defp clean_page("/" <> _ = page) do
    page |> String.replace(~r/[[:cntrl:]\s]/u, "") |> String.slice(0, @page_max)
  end

  defp clean_page(_page), do: "/"

  defp clean_kind(kind) do
    kind = to_string(kind)
    if kind in Lead.kinds(), do: kind, else: "other"
  end

  @doc "(202) 555-0147 for 10 digits; anything else as is."
  def format_phone(<<a::binary-size(3), b::binary-size(3), c::binary-size(4)>>),
    do: "(#{a}) #{b}-#{c}"

  def format_phone(phone), do: phone || ""

  # ── Limits (ETS) ──

  # Atomic: of two requests at the same moment for one phone, only one claims it.
  defp claim_phone(phone, now) do
    key = {:phone, phone}

    :ets.insert_new(@limits, {key, now}) or
      case :ets.lookup(@limits, key) do
        [{^key, at}] when now - at >= @phone_window_ms ->
          :ets.delete_object(@limits, {key, at})
          :ets.insert_new(@limits, {key, now})

        _ ->
          false
      end
  end

  defp release_phone(phone), do: :ets.delete(@limits, {:phone, phone})

  @doc """
  Counts one request from `ip`. `:ok` or `:limited` (more than 3 in this 10-minute window).
  `scope` keeps each form's count apart (`:call` = Talk to Jay).
  """
  def hit_ip(ip, scope \\ :call)
  def hit_ip(nil, _scope), do: :ok

  def hit_ip(ip, scope) do
    bucket = div(now_ms(), @ip_window_ms)
    key = {:ip, {scope, ip}, bucket}
    count = :ets.update_counter(@limits, key, 1, {key, 0})
    if count > @ip_max, do: :limited, else: :ok
  end

  defp over_hour_cap?(now) do
    hour = div(now, @hour_ms)
    :ets.update_counter(@limits, {:hour, hour}, 1, {{:hour, hour}, 0}) > @hour_cap
  end

  @doc "True when this hour's requests are used up (the widget shows call/email instead)."
  def texts_capped? do
    hour = div(now_ms(), @hour_ms)

    case :ets.whereis(@limits) != :undefined and :ets.lookup(@limits, {:hour, hour}) do
      [{_, count}] -> count >= @hour_cap
      _ -> false
    end
  end

  defp alert_cap_once(admin_phone, now) do
    hour = div(now, @hour_ms)

    if :ets.insert_new(@limits, {{:cap_alert, hour}, true}) do
      message =
        "Talk to Jay hit #{@hour_cap} requests this hour. The button shows call/email until the next hour. " <>
          "Leads: #{leads_url()}"

      Task.Supervisor.start_child(Udo.TaskSupervisor, fn ->
        SnsClient.publish(admin_phone, message)
      end)
    end
  end

  # Old phones, IP windows and hours.
  defp cleanup(now) do
    phone_cutoff = now - @phone_window_ms
    ip_bucket = div(now, @ip_window_ms)
    hour = div(now, @hour_ms)

    :ets.select_delete(@limits, [
      {{{:phone, :_}, :"$1"}, [{:<, :"$1", phone_cutoff}], [true]},
      {{{:ip, :_, :"$1"}, :_}, [{:<, :"$1", ip_bucket}], [true]},
      {{{:hour, :"$1"}, :_}, [{:<, :"$1", hour}], [true]},
      {{{:cap_alert, :"$1"}, :_}, [{:<, :"$1", hour}], [true]}
    ])
  end

  defp now_ms, do: System.system_time(:millisecond)

  # ── Admin (/a/leads) ──

  @doc "Leads for the admin page: open first, newest first. `filters`: \"source\", \"kind\"."
  def list(filters \\ %{}, limit \\ 50) do
    Lead
    |> filter(:source, filters["source"])
    |> filter(:kind, filters["kind"])
    |> order_by([l], desc: l.status == "open", desc: l.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  defp filter(query, _field, value) when value in [nil, ""], do: query
  defp filter(query, field, value), do: where(query, [l], field(l, ^field) == ^value)

  @doc "Sources that exist, for the filter dropdown."
  def sources, do: Repo.all(from l in Lead, distinct: true, select: l.source, order_by: l.source)

  @doc """
  For each lead with a phone: which request from that phone it is (1 = first).
  `%{lead_id => n}`, for the "2nd request" badge.
  """
  def repeat_counts(leads) do
    phones = leads |> Enum.map(& &1.phone) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    from(l in Lead,
      where: l.phone in ^phones,
      select: {l.id, over(row_number(), partition_by: l.phone, order_by: l.inserted_at)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Number of open leads (dashboard card)."
  def count_open, do: Repo.aggregate(from(l in Lead, where: l.status == "open"), :count)

  @doc "Checks a lead off (done, when and by whom), or undoes it."
  def toggle_check(id, admin_id) do
    case Repo.get(Lead, id) do
      nil ->
        {:error, :not_found}

      %Lead{status: "open"} = lead ->
        lead
        |> Ecto.Changeset.change(
          status: "done",
          checked_at: DateTime.utc_now(),
          checked_by: admin_id
        )
        |> Repo.update()

      lead ->
        lead
        |> Ecto.Changeset.change(status: "open", checked_at: nil, checked_by: nil)
        |> Repo.update()
    end
  end

  @doc "Deletes a junk lead."
  def delete(id) do
    case Repo.get(Lead, id) do
      nil -> {:error, :not_found}
      lead -> Repo.delete(lead)
    end
  end
end
