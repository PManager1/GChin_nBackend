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

  Restaurant claim (`claim_restaurant/1`, /owner and /claimstore): an owner or manager claims
  their restaurant, in any US zip. Saved with source "seat_claim"; `name` is the person, `data`
  has the restaurant, zip, address, role, who sent them (`ref`) and, when a Google suggestion
  was picked, its map point. Texts the admin like Talk to Jay. The owner then finishes setup on
  /merchant, which makes their brand (Udo.Brands); Jay approves it on /a/leads. Older leads
  with source "store_claim" (the old /claimstore) are kept as records.

  Owner waitlist (`join_waitlist/1`, /owner): an owner outside the US. Saved with source
  "owner_waitlist"; `name` is the city, plus the email. No text.

  Driver invite (`driver_ref/1`, /drive after a card scan at /d/CODE): a driver leaves a name and
  phone. Saved with source "driver_ref", kind "driver"; `data` has the restaurant code, its name,
  and the texts consent (`consent`, `consent_at`, ISO 8601 UTC). No text. Linked to the restaurant
  later, when the person becomes a driver (Udo.Referrals.attach_driver_ref/1).

  Creator application (`creator_apply/1`, /influencer): a food creator asks to talk. Saved with
  source "creator_apply", kind "other" (the leads_kind check allows no new kinds); `data` has
  their handles, city and what they said about restaurant owners. Emails the admin
  (Udo.Mailer.notify_admin/4, reply-to = the creator) in the background. A filled honeypot box
  (`website`) is a bot: answered OK, nothing saved or sent.

  Spam / cost limits live in memory (ETS table, created at boot), so a restart
  resets them and each server counts on its own:
    * same phone: one request per 10 minutes (a repeat is answered OK, nothing saved)
    * same IP: 3 requests per 10 minutes
    * everyone: 30 requests per hour; the first time it's hit, one alert text to the admin
    * restaurant requests: 3 per IP per 10 minutes (counted apart from Talk to Jay)
    * restaurant claims, owner waitlist, driver invites and creator applications: 3 per IP
      per 10 minutes each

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

  defp leads_url, do: Udo.SiteVariables.site_url() <> "/a/leads"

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

  # ── Restaurant claim (/owner and /claimstore) ──
  #
  # Both pages save the claim with claim_restaurant/1 (source "seat_claim"), then send the owner to
  # /merchant?claim=TOKEN (claim_token/1). There they log in by text code and finish setup, which
  # creates their brand (Udo.Brands.create_owner_brand/3). Jay approves it on /a/leads. The lead
  # stays as Jay's record of the call; these `data` keys follow the claim:
  #   code_sent_at       first login text sent from the setup box (the phone is locked after it)
  #   phone_verified_at  the owner logged in with the claim's phone
  #   setup_done_at      setup finished; `brand_id` is the brand it made
  #   terms_version, terms_agreed_at   the merchant terms they accepted (UdoWeb.MerchantTerms)
  #   menu_url           the menu link they sent from /merchant (Jay turns it into products)
  #   referral_note      "already_referred" when the `ref` couldn't be credited at approval

  @claim_salt "restaurant claim"
  @claim_token_age 24 * 60 * 60
  @roles ~w(Owner Manager)

  @doc """
  A restaurant owner or manager claims their restaurant on /owner or /claimstore. `attrs`:
  `name`, `phone`, `restaurant`, `address` (the street; /claimstore's may be the full address),
  and optional `email`, `role` ("Owner"/"Manager"), `zip`, `place` (a picked Google suggestion:
  lat, lng, city, zip, place_id), `ref` (who sent them), `page` and `ip`. Any US zip. A zip is
  needed, or an address that ends in one. The setup box on /merchant doesn't ask again.
  Texts the admin like Talk to Jay. Returns `{:ok, lead}`, `{:error, :invalid, message}`,
  `{:error, :limited}` or `{:error, :unavailable}`.
  """
  def claim_restaurant(attrs) do
    with {:ok, fields} <- validate_claim(attrs),
         :ok <- hit_ip(attrs[:ip], :seat_claim) do
      save_claim(fields)
    else
      :limited ->
        Logger.info("[leads] seat_claim limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp validate_claim(attrs) do
    place = attrs[:place] || %{}
    name = clean_name(attrs[:name])
    restaurant = clean_name(attrs[:restaurant])
    phone = phone_digits(attrs[:phone])
    email = clip(attrs[:email], 160)
    address = clip(attrs[:address], 250)
    zip = Enum.find([clip(place[:zip], 10), clip(attrs[:zip], 10), zip_in(address)], "", &(&1 != ""))

    cond do
      name == "" -> {:error, :invalid, "Please add your name."}
      restaurant == "" -> {:error, :invalid, "Add your restaurant's name."}
      is_nil(phone) -> {:error, :invalid, "Please enter a 10-digit phone number."}
      address == "" -> {:error, :invalid, "Add your restaurant's street address."}
      not Regex.match?(~r/^\d{5}$/, zip) -> {:error, :invalid, "Enter a 5-digit zip code."}
      email != "" and not Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, email) -> {:error, :invalid, "Enter a valid email."}
      true ->
        {:ok,
         %{
           name: name,
           phone: phone,
           email: email,
           data: %{
             "restaurant" => restaurant,
             "zip" => zip,
             "address" => address,
             "role" => if(attrs[:role] in @roles, do: attrs[:role], else: "Owner"),
             "ref" => attrs[:ref] |> clip(30) |> String.upcase(),
             "page" => if(attrs[:page] == "/claimstore", do: "/claimstore", else: "/owner"),
             "city" => clip(place[:city], 80),
             "lat" => place[:lat],
             "lng" => place[:lng],
             "place_id" => clip(place[:place_id], 300)
           }
         }}
    end
  end

  # "412 H St NE, Washington, DC 20002, USA" → "20002".
  defp zip_in(address) do
    case Regex.run(~r/\b(\d{5})(?:-\d{4})?(?:,?\s*(?:USA|United States))?\s*$/i, address) do
      [_, zip] -> zip
      _ -> ""
    end
  end

  defp save_claim(fields) do
    attrs = %{
      source: "seat_claim",
      kind: "restaurant",
      name: fields.name,
      phone: fields.phone,
      email: if(fields.email == "", do: nil, else: fields.email),
      data: fields.data |> Map.put("text", "pending") |> Map.reject(fn {_k, v} -> v in [nil, ""] end)
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] seat_claim saved")

        case SiteVariables.admin_phone() do
          phone when phone in [nil, ""] -> set_text_status(lead.id, "failed")
          admin_phone -> Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> text_admin(lead, admin_phone) end)
        end

        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] seat_claim save failed")
        {:error, :unavailable}
    end
  end

  @doc "The signed `?claim=` value for /merchant: the lead id, good for one day, can't be faked."
  def claim_token(%Lead{id: id}), do: Phoenix.Token.sign(UdoWeb.Endpoint, @claim_salt, id)

  @doc "The claim for a `?claim=` value, or nil (bad, expired, or not a claim)."
  def claim_from_token(token) when is_binary(token) do
    with {:ok, id} <- Phoenix.Token.verify(UdoWeb.Endpoint, @claim_salt, token, max_age: @claim_token_age),
         %Lead{source: "seat_claim"} = lead <- get_lead(id) do
      lead
    else
      _ -> nil
    end
  end

  def claim_from_token(_token), do: nil

  @doc """
  The newest claim with the user's phone whose setup isn't finished, or nil. Brings the setup
  box back when the owner returns after the `?claim=` link expired.
  """
  def unfinished_claim_for(nil), do: nil

  def unfinished_claim_for(%Udo.Accounts.User{phone: phone}) do
    case phone_digits(phone) do
      nil ->
        nil

      digits ->
        Repo.one(
          from l in Lead,
            where:
              l.source == "seat_claim" and l.phone == ^digits and
                is_nil(fragment("?->>'setup_done_at'", l.data)),
            order_by: [desc: l.inserted_at],
            limit: 1
        )
    end
  end

  @doc """
  "Wrong number? Change it" in the setup box. Only before the first login text is sent, so a
  shared ?claim= link can't be pointed at someone else's phone. Returns `{:ok, lead}` or
  `{:error, :invalid, message}`.
  """
  def change_claim_phone(%Lead{} = lead, phone) do
    lead = Repo.reload(lead)

    cond do
      lead.data["code_sent_at"] -> {:error, :invalid, "We already texted that number. Call Jay to change it."}
      is_nil(phone_digits(phone)) -> {:error, :invalid, "Please enter a 10-digit phone number."}
      true -> lead |> Lead.changeset(%{phone: phone_digits(phone)}) |> Repo.update() |> admin_saved("claim phone changed lead=#{lead.id}")
    end
  end

  @doc "Merges keys into a claim's `data` (setup steps, menu link). Blank values are removed."
  def update_claim(%Lead{} = lead, map), do: put_data(Repo.reload(lead) || lead, stamp(map))

  defp stamp(map), do: Map.new(map, fn {k, v} -> {k, if(v == :now, do: DateTime.utc_now() |> DateTime.to_iso8601(), else: v)} end)

  @doc "The state for a zip in the DC area (DC, nearby Maryland and Virginia), or nil."
  def state_for_zip(zip) do
    case zip |> to_string() |> String.slice(0, 3) do
      p when p in ~w(200 201 202 203 204 205) -> "DC"
      p when p in ~w(206 207 208 209) -> "MD"
      p when p in ~w(220 221 222 223) -> "VA"
      _ -> nil
    end
  end

  @doc "City prefilled in Jay's Approve form: Washington for DC zips. Elsewhere a zip doesn't say."
  def city_for_zip(zip), do: if(state_for_zip(zip) == "DC", do: "Washington", else: "")

  @doc "A lead by id, or nil (also for a malformed id)."
  def get_lead(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(Lead, id)
      :error -> nil
    end
  end

  # Merges keys into `data` (blank values removed) and saves. Other keys stay.
  defp put_data(lead, map) do
    data = lead.data |> Map.merge(map) |> Map.reject(fn {_k, v} -> v in [nil, ""] end)

    case lead |> Lead.changeset(%{data: data}) |> Repo.update() do
      {:ok, lead} -> {:ok, lead}
      {:error, _} -> {:error, :invalid, "Couldn't save. Please try again."}
    end
  end

  # ── Owner waitlist (/owner, outside the US) ──

  @doc """
  An owner outside the US joins the waitlist. Works for any country: `email`, `city`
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

  # ── Creator application (/influencer) ──

  @doc """
  A food creator asks to talk. `attrs`: `name`, `email`, `handles`, `city`, `knows_owners`
  (optional), `website` (the honeypot: people leave it empty), `ip`. Returns `{:ok, lead}`,
  `{:ok, :ignored}` (honeypot filled), `{:error, :invalid, message}`, `{:error, :limited}` or
  `{:error, :unavailable}`. The email to the admin is sent after this returns.
  """
  def creator_apply(attrs) do
    with :ok <- honeypot(attrs[:website]),
         {:ok, fields} <- validate_creator(attrs),
         :ok <- hit_ip(attrs[:ip], :creator_apply) do
      save_creator(fields, attrs[:ip])
    else
      :bot ->
        Logger.info("[leads] creator_apply ignored")
        {:ok, :ignored}

      :limited ->
        Logger.info("[leads] creator_apply limited")
        {:error, :limited}

      error ->
        error
    end
  end

  defp honeypot(value), do: if(clip(value, 200) == "", do: :ok, else: :bot)

  defp validate_creator(attrs) do
    name = clean_name(attrs[:name])
    email = attrs[:email] |> to_string() |> String.trim()
    # clean_name stops at 60; handles can be longer ("@a, @b on TikTok").
    handles = attrs[:handles] |> to_string() |> String.replace(~r/[[:cntrl:]\s]+/u, " ") |> clip(120)
    city = attrs[:city] |> clean_name() |> String.slice(0, 80)

    cond do
      name == "" ->
        {:error, :invalid, "Please add your name."}

      not (String.length(email) <= 160 and Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, email)) ->
        {:error, :invalid, "Enter a valid email."}

      handles == "" ->
        {:error, :invalid, "Add your Instagram or TikTok handle."}

      city == "" ->
        {:error, :invalid, "Add your city."}

      true ->
        knows_owners = clip(attrs[:knows_owners], 1_000)
        {:ok, %{name: name, email: email, handles: handles, city: city, knows_owners: knows_owners}}
    end
  end

  defp save_creator(fields, ip) do
    attrs = %{
      source: "creator_apply",
      kind: "other",
      name: fields.name,
      email: fields.email,
      data:
        %{
          "handles" => fields.handles,
          "city" => fields.city,
          "knows_owners" => fields.knows_owners,
          "page" => "/influencer"
        }
        |> Map.reject(fn {_k, v} -> v == "" end)
    }

    case %Lead{} |> Lead.changeset(attrs) |> Repo.insert() do
      {:ok, lead} ->
        Logger.info("[leads] creator_apply saved")
        Task.Supervisor.start_child(Udo.TaskSupervisor, fn -> email_creator(fields, ip) end)
        {:ok, lead}

      {:error, _changeset} ->
        Logger.error("[leads] creator_apply save failed")
        {:error, :unavailable}
    end
  end

  # The lead is already saved, so a failed email only means Jay finds it on /a/leads instead.
  defp email_creator(fields, ip) do
    text =
      "A creator asked to talk.\n\nName: #{fields.name}\nEmail: #{fields.email}\nHandles: #{fields.handles}\n" <>
        "City: #{fields.city}\nKnows restaurant owners: #{fields.knows_owners}\n\nLeads: #{leads_url()}?source=creator_apply\n"

    Udo.Mailer.notify_admin("Creator application: #{fields.name}", text, fields.email, ip)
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

  # Details in `data` Jay can edit on /a/leads, by source. Every lead also gets "city".
  # Codes, account links, confirmation, text status and consent are never edited here.
  @edit_fields %{
    "restaurant_request" => ~w(zip),
    "store_claim" => ~w(business role address zip),
    "seat_claim" => ~w(restaurant role address street suite zip state menu_url),
    "owner_waitlist" => ~w(zip)
  }
  @field_max %{
    "city" => 80, "zip" => 12, "state" => 2, "business" => 120, "role" => 20, "address" => 250,
    "restaurant" => 60, "menu_url" => 300, "street" => 120, "suite" => 30
  }

  @doc "The `data` keys the /a/leads form can edit for a lead from `source` (city last)."
  def edit_fields(source), do: Map.get(@edit_fields, source, []) ++ ["city"]

  @doc """
  Jay adds a lead by hand on /a/leads (someone who called or walked in). `attrs` (form params):
  "name", "phone", "email", "kind", "city", "note". Saved with source "manual"; `data` has the
  city, note and who added it. Returns `{:ok, lead}` or `{:error, :invalid, message}`.
  """
  def add_lead(attrs, admin_id) do
    with {:ok, fields} <- validate_manual(attrs),
         {:ok, extra} <- extra_data("manual", attrs) do
      data =
        %{"note" => fields.note, "added_by" => admin_id, "page" => "/a/leads"}
        |> Map.merge(extra)
        |> Map.reject(fn {_k, v} -> v in [nil, ""] end)

      %Lead{}
      |> Lead.changeset(Map.merge(Map.take(fields, [:name, :phone, :email, :kind]), %{source: "manual", data: data}))
      |> Repo.insert()
      |> admin_saved("manual saved")
    end
  end

  @doc """
  Jay edits any lead on /a/leads: name, phone, email, kind, note, and the details in
  `edit_fields/1` (a blank one is removed). Other `data` keys (codes, account link, seat
  confirmation) stay. A restaurant request's match key follows its new name.
  Returns `{:ok, lead}`, `{:error, :not_found}` or `{:error, :invalid, message}`.
  """
  def edit_lead(id, attrs) do
    with %Lead{} = lead <- get_lead(id) || {:error, :not_found},
         {:ok, fields} <- validate_manual(attrs),
         {:ok, extra} <- extra_data(lead.source, attrs) do
      data =
        lead.data
        |> Map.merge(extra)
        |> Map.put("note", fields.note)
        |> then(&if(lead.source == "restaurant_request", do: Map.put(&1, "restaurant_key", restaurant_key(fields.name)), else: &1))
        |> Map.reject(fn {_k, v} -> v in [nil, ""] end)

      lead
      |> Lead.changeset(Map.merge(Map.take(fields, [:name, :phone, :email, :kind]), %{data: data}))
      |> Repo.update()
      |> admin_saved("edited lead=#{lead.id}")
    end
  end

  defp admin_saved({:ok, lead}, what) do
    Logger.info("[leads] #{what}")
    {:ok, lead}
  end

  defp admin_saved({:error, _changeset}, _what), do: {:error, :invalid, "Couldn't save. Please try again."}

  # The editable details from the form, cleaned. Only keys in the form are touched.
  defp extra_data(source, attrs) do
    extra =
      for key <- edit_fields(source), Map.has_key?(attrs, key), into: %{} do
        value = if key == "restaurant", do: clean_name(attrs[key]), else: clip(attrs[key], @field_max[key])
        {key, if(key == "state", do: String.upcase(value), else: value)}
      end

    cond do
      extra["state"] not in [nil, ""] and not Regex.match?(~r/^[A-Z]{2}$/, extra["state"]) ->
        {:error, :invalid, "State is two letters, like DC."}

      source == "seat_claim" and Map.has_key?(extra, "restaurant") and extra["restaurant"] == "" ->
        {:error, :invalid, "Add the restaurant's name."}

      true ->
        {:ok, extra}
    end
  end

  # Name is required; phone and email are optional, but checked when given.
  defp validate_manual(attrs) do
    name = clean_name(attrs["name"])
    phone_in = attrs["phone"] |> to_string() |> String.trim()
    email = attrs["email"] |> to_string() |> String.trim()
    kind = to_string(attrs["kind"])
    note = clip(attrs["note"], 500)

    cond do
      name == "" -> {:error, :invalid, "Add a name."}
      phone_in != "" and is_nil(phone_digits(phone_in)) -> {:error, :invalid, "Phone must be 10 digits."}
      email != "" and not (String.length(email) <= 160 and Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, email)) ->
        {:error, :invalid, "Enter a valid email."}
      kind not in Lead.kinds() -> {:error, :invalid, "Pick a kind."}
      true -> {:ok, %{name: name, phone: phone_digits(phone_in), email: if(email == "", do: nil, else: email), kind: kind, note: note}}
    end
  end
end
