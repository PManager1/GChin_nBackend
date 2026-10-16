defmodule Udo.Referrals do
  @moduledoc """
  Referral codes. Every user has one active code (`users.referral_code`); the code
  they had before their last change (`users.previous_code`) still resolves to them.
  A person who signs up with a code gets one `referrals` row, which starts pending
  and becomes qualified once they do something real.
  """
  import Ecto.Query

  require Logger

  alias Udo.Accounts.User
  alias Udo.Admin.AdminProfile
  alias Udo.Referrals.Referral
  alias Udo.Repo


  # ---------------------------------------------------------------------------
  # Banned words ("config"): custom codes can't be a reserved word or contain
  # profanity; random codes can't contain either.
  # ---------------------------------------------------------------------------

  @reserved ~w(
    ADMIN ADMINISTRATOR UDO UDONOW UDO-NOW BIGSHIFT BIG-SHIFT SUPPORT HELP STAFF TEAM OFFICIAL SECURITY
    ROOT SYSTEM API APP WWW MAIL BILLING PAYMENTS REFUND FREE PROMO TEST NULL UNDEFINED
    DOORDASH UBEREATS UBER INSTACART GRUBHUB POSTMATES GOPUFF SEAMLESS CAVIAR SHIPT
  )

  # Blocked anywhere in a code (hyphens ignored): "XFUCKX" and "FU-CK" are both caught.
  @profanity_anywhere ~w(
    FUCK FCK SHIT CUNT PUSSY TWAT WANK BITCH SLUT WHORE PORN NIGG NGGR HITLER KKK RETARD
  )

  # Short words blocked only as a whole code or a whole hyphen-separated part, so real
  # names still work: BASS-PRO, ESSEX-DELI, PEACOCK-CAFE, GRAPE-JUICE, CANAL-ST.
  # Random codes (no hyphens) avoid them anywhere.
  @profanity_words ~w(
    ASS CUM SEX ANAL ANUS COCK DICK FAG DYKE NAZI NAZ XXX WTF STFU PISS SUCK RAPE FUK
    HTLR NGGA BASTARD
  )

  # No O, 0, I, 1 or L: they are easy to misread on a printed QR card.
  @alphabet ~c"ABCDEFGHJKMNPQRSTUVWXYZ23456789"
  @code_length 7
  @max_tries 10

  @doc "Reserved words a custom code can't be."
  def reserved_words, do: @reserved

  @doc """
  True when the code is a reserved word or contains profanity. `strict: true` (random
  codes) also rejects the short words anywhere in the code, not just as a whole part.
  """
  def blocked?(code, opts \\ []) do
    code = String.upcase(code)
    flat = String.replace(code, "-", "")
    parts = String.split(code, "-")
    short_words = if opts[:strict], do: &String.contains?(flat, &1), else: &(&1 in parts or &1 == flat)

    code in @reserved or flat in @reserved or
      Enum.any?(@profanity_anywhere, &String.contains?(flat, &1)) or
      Enum.any?(@profanity_words, short_words)
  end

  # ---------------------------------------------------------------------------
  # Random codes
  # ---------------------------------------------------------------------------

  @doc """
  A new random code like "K7M2QX4": 7 characters from the safe alphabet, from a
  cryptographically secure source. Skips banned and taken codes. Used as the
  `autogenerate` of `User.referral_code`, so every new user gets one.
  """
  def generate_code, do: generate_code(@max_tries)

  defp generate_code(0), do: raise("could not find a free referral code")

  defp generate_code(tries) do
    code = random_code()
    if blocked?(code, strict: true) or taken?(code), do: generate_code(tries - 1), else: code
  end

  defp random_code do
    size = length(@alphabet)

    for <<byte <- :crypto.strong_rand_bytes(@code_length)>>, into: "" do
      <<Enum.at(@alphabet, rem(byte, size))>>
    end
  end

  @doc "True when any user has this code as their active or previous code. Codes only live on users."
  def taken?(code) do
    code = String.upcase(code)
    Repo.exists?(from u in User, where: u.referral_code == ^code or u.previous_code == ^code)
  end

  @doc """
  Up to 3 free codes made from a restaurant's name, best first, for the /merchant setup box.
  Short and simple: 4 characters, no hyphens ("Ben's Pho House" → ["BENS", "BEPH", "BPHO"]).
  Only when every 4-character option is taken does it try 5, then 6, up to 8. Each one
  passes validate_code/1 and nobody has it.
  """
  def suggest_codes(name) do
    words =
      name
      |> to_string()
      |> String.upcase()
      |> String.replace(~r/['’`]/u, "")
      |> String.replace(~r/[^A-Z0-9]+/, " ")
      |> String.split()
      |> Enum.reject(&(&1 in ~w(THE AND OF)))

    Enum.find_value(4..8, [], fn size ->
      case size |> code_shapes(words) |> Enum.uniq() |> Enum.filter(&free_code?/1) do
        [] -> nil
        free -> Enum.take(free, 3)
      end
    end)
  end

  # Codes of exactly `size` characters from the name's words: the start of the name, mixes of
  # the first two words, initials, then the start of the name with a number on the end.
  defp code_shapes(_size, []), do: []

  defp code_shapes(size, [first | rest] = words) do
    joined = Enum.join(words)
    second = List.first(rest) || ""
    initials = Enum.map_join(words, &String.first/1)

    letters =
      [
        joined,
        String.slice(first, 0, 2) <> second,
        String.slice(first, 0, 1) <> second,
        String.slice(first, 0, 3) <> second,
        initials <> String.slice(joined, 1, size)
      ]
      |> Enum.map(&String.slice(&1, 0, size))

    # A short name is filled up with the number: "Jo" → "JO22", "JO33".
    numbered =
      for n <- 2..9 do
        d = Integer.to_string(n)
        String.slice(joined <> String.duplicate(d, size), 0, size - 1) <> d
      end

    Enum.filter(letters ++ numbered, &(String.length(&1) == size))
  end

  defp free_code?(code), do: match?({:ok, _}, validate_code(code)) and not taken?(code)

  @doc """
  The user, with a code. Users made before referral codes existed (and not yet
  backfilled) get one now.
  """
  def ensure_code(%User{referral_code: code} = user) when is_binary(code), do: user

  def ensure_code(%User{} = user) do
    # `is_nil` guard: if another request gave this user a code first, keep that one.
    from(u in User, where: u.id == ^user.id and is_nil(u.referral_code))
    |> Repo.update_all(set: [referral_code: generate_code()])

    Repo.get!(User, user.id)
  end

  @doc "The shareable link for a code, on this site (https://<site host>/r/CODE)."
  def link(code), do: Udo.SiteVariables.site_url() <> "/r/" <> code

  # ---------------------------------------------------------------------------
  # Custom codes
  # ---------------------------------------------------------------------------

  # 3–30 characters: letters, digits and single hyphens, not at either end.
  @code_format ~r/^[A-Z0-9](?:[A-Z0-9]|-(?!-)){1,28}[A-Z0-9]$/
  @change_every_days 30

  @doc """
  Checks a custom code. Returns `{:ok, "JOES-PIZZA"}` (trimmed, uppercase) or
  `{:error, rule}`: `:too_short`, `:too_long`, `:bad_format`, `:reserved` or `:not_allowed`.
  """
  def validate_code(code) when is_binary(code) do
    code = code |> String.trim() |> String.upcase()

    cond do
      String.length(code) < 3 -> {:error, :too_short}
      String.length(code) > 30 -> {:error, :too_long}
      not Regex.match?(@code_format, code) -> {:error, :bad_format}
      code in @reserved or String.replace(code, "-", "") in @reserved -> {:error, :reserved}
      blocked?(code) -> {:error, :not_allowed}
      true -> {:ok, code}
    end
  end

  def validate_code(_), do: {:error, :bad_format}

  @doc "A short, plain message for each rule (shown to users and admins)."
  def error_message(:too_short), do: "Code must be at least 3 characters."
  def error_message(:too_long), do: "Code can be at most 30 characters."
  def error_message(:bad_format), do: "Use letters, numbers and single hyphens (not at the start or end)."
  def error_message(:reserved), do: "That word is reserved."
  def error_message(:not_allowed), do: "That code isn't allowed."
  def error_message(:taken), do: "That code is already taken."
  def error_message(:same), do: "That's already the current code."
  def error_message(:too_soon), do: "The code can only be changed once every #{@change_every_days} days."
  def error_message(:note_required), do: "Please add a note."
  def error_message(:not_found), do: "Not found."
  def error_message(:not_allowed_now), do: "That action doesn't fit this referral's status."
  def error_message(other), do: "Something went wrong (#{inspect(other)})."

  @doc """
  Changes a user's code. The old code moves to `previous_code` (and keeps working);
  any older one stops working. Users can change once per 30 days; `admin: true` skips
  that limit and doesn't use up the user's change. Returns `{:ok, user}` or `{:error, rule}`.
  """
  def change_code(%User{} = user, new_code, opts \\ []) do
    with {:ok, code} <- validate_code(new_code) do
      Repo.transaction(fn ->
        # Two people asking for the same code at once: the second waits, then sees it taken.
        Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [code])
        user = Repo.get!(User, user.id)

        cond do
          code == user.referral_code -> Repo.rollback(:same)
          taken_by_other?(code, user.id) -> Repo.rollback(:taken)
          not opts[:admin] and too_soon?(user) -> Repo.rollback(:too_soon)
          true -> :ok
        end

        set = [referral_code: code, previous_code: user.referral_code]
        set = if opts[:admin], do: set, else: [{:referral_code_changed_at, now()} | set]

        from(u in User, where: u.id == ^user.id) |> Repo.update_all(set: set)
        Repo.get!(User, user.id)
      end)
    end
  rescue
    # The unique index caught a code taken outside this function.
    Ecto.ConstraintError -> {:error, :taken}
    e in Postgrex.Error ->
      if match?(%{postgres: %{code: :unique_violation}}, e), do: {:error, :taken}, else: reraise(e, __STACKTRACE__)
  end

  # The user's own previous code is fine: changing back just swaps the two. A seat claim's
  # invite code (data.ref_code) counts too, unless that seat is linked to this user: otherwise
  # resolve_code/1 would send the restaurant's old invite links to someone else.
  defp taken_by_other?(code, user_id) do
    Repo.exists?(
      from u in User,
        where: (u.referral_code == ^code or u.previous_code == ^code) and u.id != ^user_id
    )
  end

  @doc """
  /a/leads "Change owner": the restaurant's code moves from `from` (say, the manager who
  claimed) to `to` (the real owner), so printed cards keep working and credit the right
  person. `from` gets a new random code and loses its previous code (so the shop code no
  longer points to them); `to` keeps their own old code as `previous_code`. Each user keeps
  only one old code, so older ones are dropped: they're returned (`lost`) so they can be logged.
  Returns `{:ok, %{to: user, lost: [code]}}` or `{:error, reason}`.
  """
  def move_code(%User{} = from, %User{} = to) do
    Repo.transaction(fn ->
      from = Repo.get!(User, from.id)
      to = Repo.get!(User, to.id)
      code = from.referral_code
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [code])

      # Free the shop code first: both codes are unique across users.
      from(u in User, where: u.id == ^from.id)
      |> Repo.update_all(set: [referral_code: generate_code(), previous_code: nil])

      from(u in User, where: u.id == ^to.id)
      |> Repo.update_all(set: [referral_code: code, previous_code: to.referral_code])

      %{to: Repo.get!(User, to.id), lost: Enum.reject([from.previous_code, to.previous_code], &is_nil/1)}
    end)
  end

  defp too_soon?(%User{referral_code_changed_at: nil}), do: false

  defp too_soon?(%User{referral_code_changed_at: at}),
    do: DateTime.diff(now(), at, :day) < @change_every_days

  defp now, do: DateTime.utc_now()

  # ---------------------------------------------------------------------------
  # One lookup for every code. /drive, driver linking and (later) /r/ and
  # /claimstore credit all go through resolve_code/1, so they can't disagree.
  # ---------------------------------------------------------------------------

  @doc """
  Who a code belongs to: `%{user: user, restaurant: name | nil}`, or nil when nobody has it.
  Checks a user's `referral_code`, then a user's `previous_code`. Trims and uppercases
  first, so callers can pass what they got. `restaurant` is only set once Jay has approved
  the user's brand (`brands.owner_approved_at`): anyone can type any name on /owner, and
  /drive shows it to drivers.
  """
  def resolve_code(code) when is_binary(code) do
    case code |> String.trim() |> String.upcase() do
      "" -> nil
      code -> do_resolve(code)
    end
  end

  def resolve_code(_), do: nil

  defp do_resolve(code) do
    user =
      Repo.one(from u in User, where: u.referral_code == ^code, limit: 1) ||
        Repo.one(from u in User, where: u.previous_code == ^code, limit: 1)

    if user, do: %{user: user, restaurant: seat_restaurant(user.id)}
  end

  @doc "The restaurant name for a code (see resolve_code/1), or nil."
  def restaurant_for_code(code) do
    case resolve_code(code) do
      %{restaurant: name} -> name
      nil -> nil
    end
  end

  # The name of the user's approved brand (Udo.Brands), or nil.
  defp seat_restaurant(user_id) do
    Repo.one(
      from b in Udo.Brands.Brand,
        where: b.owner_user_id == ^user_id and not is_nil(b.owner_approved_at),
        order_by: [desc: b.owner_approved_at],
        limit: 1,
        select: b.name
    )
  end

  # ---------------------------------------------------------------------------
  # Driver cards: a driver scans a restaurant's card (/d/CODE), leaves a phone on
  # /drive (lead source "driver_ref"), and is linked to the restaurant when they
  # become a driver: never at signup, so a customer who scanned isn't caught.
  # ---------------------------------------------------------------------------

  @driver_ref_days 60
  @tried :driver_ref_tried
  @tried_window_s 24 * 60 * 60

  @doc "Creates the in-memory \"already tried\" table for set_online. Called once from Udo.Application."
  def init_driver_ref_tried do
    if :ets.whereis(@tried) == :undefined, do: :ets.new(@tried, [:named_table, :public, :set])
    :ok
  end

  @doc """
  Links a new driver to the restaurant whose card they scanned. Finds the newest
  `driver_ref` lead with the driver's phone (last #{@driver_ref_days} days, not linked yet)
  and credits the code's owner with a `:qr` referral. The lead is stamped either way:
  `linked: true`, or `linked: false` with an `unlinked_reason`: "pending_owner" (no user has
  the code yet; credit_pending_drivers/1 retries), "already_referred"
  or "self_referral" (both final). Safe to call any number of times.
  Returns `{:ok, :linked | reason}` or `:skip`.
  """
  def attach_driver_ref(user_id) do
    with %User{phone: phone} = driver when is_binary(phone) <- get_user(user_id),
         digits when is_binary(digits) <- Udo.Leads.phone_digits(phone),
         %Udo.Lead{} = lead <- newest_driver_ref(digits) do
      owner =
        case resolve_code(lead.data["ref_code"]) do
          %{user: owner} -> owner
          nil -> nil
        end

      {:ok, credit_driver(lead, driver, owner)}
    else
      _ -> :skip
    end
  end

  @doc """
  attach_driver_ref/1 at most once a day per user, for triggers that fire often (a driver
  going online). In memory, so a restart costs one extra lookup.
  """
  def attach_driver_ref_daily(user_id) do
    now = System.monotonic_time(:second)

    case :ets.lookup(@tried, user_id) do
      [{_, at}] when now - at < @tried_window_s ->
        :skip

      _ ->
        :ets.insert(@tried, {user_id, now})
        attach_driver_ref(user_id)
    end
  end

  @doc """
  When a restaurant owner gets their code (Jay approves them, or the code moves to them):
  credits the drivers who scanned it before anyone had it (leads stamped "pending_owner").
  Safe to run again. Returns how many were linked.
  """
  def credit_pending_drivers(%User{} = owner) do
    codes =
      [owner.referral_code, owner.previous_code]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&String.upcase/1)
      |> Enum.uniq()

    from(l in Udo.Lead,
      where:
        l.source == "driver_ref" and
          fragment("upper(?->>'ref_code')", l.data) in type(^codes, {:array, :string}) and
          fragment("?->>'unlinked_reason'", l.data) == "pending_owner"
    )
    |> Repo.all()
    |> Enum.map(fn lead ->
      case get_user(lead.data["user_id"]) do
        %User{} = driver -> credit_driver(lead, driver, owner)
        nil -> :skip
      end
    end)
    |> Enum.count(&(&1 == :linked))
  end

  defp newest_driver_ref(digits) do
    since = DateTime.add(now(), -@driver_ref_days, :day)

    Repo.one(
      from l in Udo.Lead,
        where:
          l.source == "driver_ref" and l.phone == ^digits and l.inserted_at >= ^since and
            is_nil(fragment("?->>'user_id'", l.data)),
        order_by: [desc: l.inserted_at],
        limit: 1
    )
  end

  # The one place that decides: linked, or why not. Stamps the lead and returns the result.
  defp credit_driver(lead, driver, owner) do
    result =
      cond do
        is_nil(owner) -> "pending_owner"
        owner.id == driver.id -> "self_referral"
        Repo.exists?(from r in Referral, where: r.referred_id == ^driver.id) -> "already_referred"
        true -> insert_driver_referral(owner, driver, lead.data["ref_code"])
      end

    data =
      case result do
        :linked -> lead.data |> Map.put("linked", true) |> Map.delete("unlinked_reason")
        reason -> lead.data |> Map.put("linked", false) |> Map.put("unlinked_reason", reason)
      end

    lead |> Ecto.Changeset.change(data: Map.put(data, "user_id", driver.id)) |> Repo.update!()
    Logger.info("[referrals] driver_ref lead=#{lead.id} driver=#{driver.id} result=#{result}")
    result
  end

  defp insert_driver_referral(owner, driver, code) do
    %Referral{}
    |> Referral.create_changeset(%{
      referrer_id: owner.id,
      referred_id: driver.id,
      code_used: String.trim(code),
      referrer_role: :restaurant,
      referred_role: :driver,
      source: :qr,
      referred_at: now()
    })
    |> Repo.insert()
    |> case do
      {:ok, _} -> :linked
      # Only the one-referral-per-person index can fail here (self was checked above).
      {:error, _} -> "already_referred"
    end
  end

  @doc """
  Who referred a restaurant owner: the code from their claim (`?ref=` on /owner or
  /claimstore). Called by Udo.Brands when Jay approves the owner, never before. One referral
  per person, so an earlier one (say, as a customer) wins. Returns `:linked`, or why not:
  "no_code", "bad_code", "self_referral" or "already_referred".
  """
  def record_restaurant_referral(%User{} = owner, code) do
    code = code |> to_string() |> String.trim() |> String.upcase()

    case code != "" && resolve_code(code) do
      false -> "no_code"
      nil -> "bad_code"
      %{user: %User{id: id}} when id == owner.id -> "self_referral"
      %{user: referrer} -> insert_restaurant_referral(referrer, owner, code)
    end
  end

  @doc "Why record_restaurant_referral/2 would not credit `code` now (nil when it would)."
  def restaurant_referral_problem(%User{} = owner, code) do
    cond do
      code in [nil, ""] -> nil
      Repo.exists?(from r in Referral, where: r.referred_id == ^owner.id) -> "already_referred"
      true -> nil
    end
  end

  defp insert_restaurant_referral(referrer, owner, code) do
    %Referral{}
    |> Referral.create_changeset(%{
      referrer_id: referrer.id,
      referred_id: owner.id,
      code_used: code,
      referrer_role: role_of_user(referrer.id),
      referred_role: :restaurant,
      source: :link,
      referred_at: now()
    })
    |> Repo.insert()
    |> case do
      {:ok, _} -> :linked
      {:error, _} -> "already_referred"
    end
  end

  # ---------------------------------------------------------------------------
  # Admin (/a/refer): search, counts, detail, actions
  # ---------------------------------------------------------------------------

  @per_page 25
  @admin_roles ~w(restaurant driver customer)

  def per_page, do: @per_page
  def admin_roles, do: @admin_roles

  # The one role rule (profiles.role / roles / is_provider): restaurant-owner →
  # "restaurant"; driver, provider or is_provider → "driver"; everyone else "customer".
  defmacrop role_of(p) do
    quote do
      fragment(
        """
        CASE
          WHEN lower(coalesce(?, '')) = 'restaurant-owner'
            OR EXISTS (SELECT 1 FROM unnest(coalesce(?, '{}'::text[])) r WHERE lower(r) = 'restaurant-owner')
            THEN 'restaurant'
          WHEN coalesce(?, false)
            OR lower(coalesce(?, '')) IN ('driver', 'provider')
            OR EXISTS (SELECT 1 FROM unnest(coalesce(?, '{}'::text[])) r WHERE lower(r) IN ('driver', 'provider'))
            THEN 'driver'
          ELSE 'customer'
        END
        """,
        field(unquote(p), :role),
        field(unquote(p), :roles),
        field(unquote(p), :is_provider),
        field(unquote(p), :role),
        field(unquote(p), :roles)
      )
    end
  end

  # The referrer's role for the row: same rule as role_of/1 above (restaurant, driver, customer).
  defp role_of_user(user_id) do
    from(p in AdminProfile, where: p.id == ^user_id, select: role_of(p))
    |> Repo.one()
    |> case do
      nil -> :customer
      role -> String.to_existing_atom(role)
    end
  end

  # First + last name, else display name, else email/phone (admin pages only).
  defmacrop display_name(p, u) do
    quote do
      fragment(
        "coalesce(nullif(trim(coalesce(?, '') || ' ' || coalesce(?, '')), ''), nullif(?, ''), ?, ?, ?)",
        field(unquote(p), :first_name),
        field(unquote(p), :last_name),
        field(unquote(p), :name),
        field(unquote(u), :email),
        field(unquote(p), :email),
        field(unquote(u), :phone)
      )
    end
  end

  @doc """
  Turns URL/form params into admin filters. Unknown or bad values are dropped,
  so a hand-edited URL can't break the page.
  """
  def admin_filters(params) do
    %{
      q: params |> Map.get("q", "") |> to_string() |> String.trim(),
      role: if(params["role"] in @admin_roles, do: params["role"]),
      has_referrals: params["has_referrals"] in ["true", "on"],
      flagged_only: params["flagged_only"] in ["true", "on"],
      from: parse_date(params["from"]),
      to: parse_date(params["to"]),
      sort: if(params["sort"] == "qualified", do: :qualified, else: :joined),
      page: parse_page(params["page"])
    }
  end

  defp parse_date(s) when is_binary(s) do
    case Date.from_iso8601(s) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp parse_date(_), do: nil

  defp parse_page(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  defp parse_page(_), do: 1

  @doc """
  One page of users with their referral counts. Returns `{rows, total}`.
  Each row: id, name, role, code, disabled, pending, qualified, rejected, total,
  joined, referred_by_id, referred_by_name, referred_at.
  Options: `per_page` (default 25; the CSV export uses bigger pages).
  """
  def admin_list(filters, opts \\ []) do
    per_page = opts[:per_page] || @per_page
    base = admin_base_query(filters)
    total = base |> exclude(:order_by) |> select([u], count(u.id)) |> Repo.one()

    rows =
      base
      |> admin_order(filters.sort)
      |> limit(^per_page)
      |> offset(^((filters.page - 1) * per_page))
      |> select([u, p: p, c: c, rb: rb, rp: rp, ru: ru], %{
        id: u.id,
        name: display_name(p, u),
        role: role_of(p),
        code: u.referral_code,
        disabled: not is_nil(u.referral_disabled_at),
        pending: coalesce(c.pending, 0),
        qualified: coalesce(c.qualified, 0),
        rejected: coalesce(c.rejected, 0),
        total: coalesce(c.total, 0),
        joined: u.inserted_at,
        referred_by_id: rb.referrer_id,
        referred_by_name: display_name(rp, ru),
        referred_at: rb.referred_at
      })
      |> Repo.all()

    {rows, total}
  end

  defp admin_base_query(f) do
    counts =
      from r in Referral,
        group_by: r.referrer_id,
        select: %{
          referrer_id: r.referrer_id,
          pending: filter(count(r.id), r.status == ^:pending),
          qualified: filter(count(r.id), r.status == ^:qualified),
          rejected: filter(count(r.id), r.status == ^:rejected),
          total: count(r.id)
        }

    from(u in User,
      left_join: p in AdminProfile,
      as: :p,
      on: p.id == u.id,
      left_join: c in subquery(counts),
      as: :c,
      on: c.referrer_id == u.id,
      # Who referred this user (at most one row: referred_id is unique).
      left_join: rb in Referral,
      as: :rb,
      on: rb.referred_id == u.id,
      left_join: rp in AdminProfile,
      as: :rp,
      on: rp.id == rb.referrer_id,
      left_join: ru in User,
      as: :ru,
      on: ru.id == rb.referrer_id
    )
    |> filter_search(f.q)
    |> filter_role(f.role)
    |> filter_has_referrals(f.has_referrals)
    |> filter_flagged(f.flagged_only)
    |> filter_dates(f.from, f.to)
  end

  defp filter_search(query, ""), do: query

  defp filter_search(query, q) do
    like = "%" <> (q |> String.downcase() |> escape_like()) <> "%"
    code_prefix = (q |> String.upcase() |> escape_like()) <> "%"

    # The two name checks match the trigram index expressions on profiles exactly.
    where(
      query,
      [u, p: p],
      fragment("lower(coalesce(?, '') || ' ' || coalesce(?, '')) LIKE ?", p.first_name, p.last_name, ^like) or
        fragment("lower(coalesce(?, '')) LIKE ?", p.name, ^like) or
        ilike(u.email, ^like) or ilike(p.email, ^like) or ilike(u.phone, ^like) or
        like(u.referral_code, ^code_prefix) or like(u.previous_code, ^code_prefix)
    )
  end

  defp escape_like(s), do: String.replace(s, ~r/[\\%_]/, "\\\\\\0")

  defp filter_role(query, nil), do: query
  defp filter_role(query, role), do: where(query, [p: p], role_of(p) == ^role)

  defp filter_has_referrals(query, false), do: query
  defp filter_has_referrals(query, true), do: where(query, [c: c], c.total > 0)

  # Users with a flagged referral, as referrer or as the referred person.
  defp filter_flagged(query, false), do: query

  defp filter_flagged(query, true) do
    flagged = from r in Referral, where: not is_nil(r.flagged_at), select: r.referrer_id
    where(query, [u, rb: rb], u.id in subquery(flagged) or not is_nil(rb.flagged_at))
  end

  # Date referred: the user referred someone, or was referred, in the range.
  defp filter_dates(query, nil, nil), do: query

  defp filter_dates(query, from, to) do
    from_at = from && DateTime.new!(from, ~T[00:00:00], "Etc/UTC")
    to_at = to && DateTime.new!(Date.add(to, 1), ~T[00:00:00], "Etc/UTC")

    in_range =
      Referral
      |> then(&if from_at, do: where(&1, [r], r.referred_at >= ^from_at), else: &1)
      |> then(&if to_at, do: where(&1, [r], r.referred_at < ^to_at), else: &1)

    referrers = select(in_range, [r], r.referrer_id)
    referred = select(in_range, [r], r.referred_id)
    where(query, [u], u.id in subquery(referrers) or u.id in subquery(referred))
  end

  defp admin_order(query, :qualified),
    do: order_by(query, [u, c: c], desc: coalesce(c.qualified, 0), desc: u.inserted_at, asc: u.id)

  defp admin_order(query, :joined), do: order_by(query, [u], desc: u.inserted_at, asc: u.id)

  @doc """
  The stats strip: total referrals, how many qualified, the qualified rate (0–100)
  and counts per role pair, e.g. `%{{"restaurant", "customer"} => 12}`.
  """
  def admin_stats do
    rows =
      Repo.all(
        from r in Referral,
          group_by: [r.referrer_role, r.referred_role, r.status],
          select: {r.referrer_role, r.referred_role, r.status, count(r.id)}
      )

    total = rows |> Enum.map(&elem(&1, 3)) |> Enum.sum()
    qualified = for({_, _, :qualified, n} <- rows, do: n) |> Enum.sum()

    pairs =
      Enum.reduce(rows, %{}, fn {from, to, _status, n}, acc ->
        Map.update(acc, {to_string(from), to_string(to)}, n, &(&1 + n))
      end)

    %{
      total: total,
      qualified: qualified,
      rate: if(total > 0, do: round(qualified * 100 / total), else: 0),
      pairs: pairs
    }
  end

  @doc """
  Everything the detail page shows for one user, or `{:error, :not_found}`:
  the user row (name, role, phone, email, codes), who referred them, and the
  people they referred (newest first, first 500).
  """
  def admin_detail(user_id) do
    with {:ok, id} <- Ecto.UUID.cast(user_id),
         %{} = user <- admin_user(id) do
      referred_by =
        Repo.one(
          from r in Referral,
            left_join: p in AdminProfile,
            on: p.id == r.referrer_id,
            left_join: u in User,
            on: u.id == r.referrer_id,
            where: r.referred_id == ^id,
            select: %{referral: r, name: display_name(p, u)}
        )

      referred =
        Repo.all(
          from r in Referral,
            left_join: p in AdminProfile,
            on: p.id == r.referred_id,
            left_join: u in User,
            on: u.id == r.referred_id,
            where: r.referrer_id == ^id,
            order_by: [desc: r.referred_at, desc: r.id],
            limit: 500,
            select: %{referral: r, name: display_name(p, u)}
        )

      {:ok, %{user: user, referred_by: referred_by, referred: referred}}
    else
      _ -> {:error, :not_found}
    end
  end

  defp admin_user(id) do
    Repo.one(
      from u in User,
        left_join: p in AdminProfile,
        on: p.id == u.id,
        where: u.id == ^id,
        select: %{
          id: u.id,
          name: display_name(p, u),
          role: role_of(p),
          phone: u.phone,
          email: coalesce(u.email, p.email),
          code: u.referral_code,
          previous_code: u.previous_code,
          disabled_at: u.referral_disabled_at,
          changed_at: u.referral_code_changed_at,
          joined: u.inserted_at
        }
    )
  end

  @doc "Admin changes a user's code (no 30-day limit). The note goes to the log."
  def admin_change_code(user_id, code, admin, note) do
    with {:ok, note} <- require_note(note),
         %User{} = user <- get_user(user_id),
         {:ok, user} <- change_code(user, code, admin: true) do
      log_admin(admin, "change_code", "user:#{user.id}", note)
      {:ok, user}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc "Admin turns a user's code off (`true`) or back on (`false`). The note goes to the log."
  def admin_set_disabled(user_id, disabled?, admin, note) do
    with {:ok, note} <- require_note(note),
         %User{} = user <- get_user(user_id) do
      at = if disabled?, do: now()
      from(u in User, where: u.id == ^user.id) |> Repo.update_all(set: [referral_disabled_at: at])
      log_admin(admin, if(disabled?, do: "disable_code", else: "enable_code"), "user:#{user.id}", note)
      {:ok, Repo.get!(User, user.id)}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc """
  An admin action on one referral: `:flag`, `:reject` (pending only), `:reverse`
  (qualified → rejected), `:qualify` (pending only, e.g. restaurants) or `:note`.
  Every action needs a note; it is added to `referrals.note` with the date and admin,
  `reviewed_by` is set, and the action is logged.
  """
  def admin_referral_action(referral_id, action, admin, note)
      when action in [:flag, :reject, :reverse, :qualify, :note] do
    with {:ok, note} <- require_note(note),
         %Referral{} = referral <- get_referral(referral_id),
         {:ok, changes} <- action_changes(action, referral) do
      line = "[#{Date.utc_today()} #{admin_name(admin)}] #{action}: #{note}"
      all_notes = if referral.note in [nil, ""], do: line, else: referral.note <> "\n" <> line

      {:ok, referral} =
        referral
        |> Ecto.Changeset.change(Map.merge(changes, %{note: all_notes, reviewed_by: admin.id}))
        |> Repo.update()

      log_admin(admin, to_string(action), "referral:#{referral.id}", note)
      {:ok, referral}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  defp action_changes(:flag, _), do: {:ok, %{flagged_at: now()}}
  defp action_changes(:note, _), do: {:ok, %{}}
  defp action_changes(:reject, %{status: :pending}), do: {:ok, %{status: :rejected, rejected_at: now()}}
  defp action_changes(:reverse, %{status: :qualified}), do: {:ok, %{status: :rejected, rejected_at: now()}}

  defp action_changes(:qualify, %{status: :pending}),
    do: {:ok, %{status: :qualified, qualified_at: now(), qualified_by: :admin}}

  defp action_changes(_, _), do: {:error, :not_allowed_now}

  defp require_note(note) when is_binary(note) do
    case String.trim(note) do
      "" -> {:error, :note_required}
      note -> {:ok, note}
    end
  end

  defp require_note(_), do: {:error, :note_required}

  defp get_user(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(User, id)
      :error -> nil
    end
  end

  defp get_referral(id) do
    case Integer.parse(to_string(id)) do
      {id, ""} -> Repo.get(Referral, id)
      _ -> nil
    end
  end

  defp admin_name(%{id: id}) do
    Repo.one(
      from u in User,
        left_join: p in AdminProfile,
        on: p.id == u.id,
        where: u.id == ^id,
        select: fragment("coalesce(nullif(?, ''), 'admin')", p.first_name)
    ) || "admin"
  end

  # Ids only, never phone numbers or emails. The note is typed by the admin.
  defp log_admin(admin, action, target, note) do
    Logger.info("[referrals] admin=#{admin.id} action=#{action} target=#{target} note=#{inspect(note)}")
  end
end
