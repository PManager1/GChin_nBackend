defmodule Udo.SiteVariables do
  @moduledoc """
  Site-wide values edited on /a/sitesettings: the company name (every page),
  the Contact Us phone + email, for the Talk to Jay widget the admin phone (gets
  the texts, never shown on the site), the call-back hours and the pages it shows on,
  and free "Content" variables (name => text) for pages to show.

  Stored in the `metadata` table as one row (id and type "site_variables"), values in
  the `data` jsonb column. Pages never read the database: they read an in-memory copy
  (`:persistent_term`). This process fills it at boot and re-reads the row every
  minute, so a save on one server reaches the others within a minute. A save also
  refreshes the copy on its own server right away. If the database is down, the last
  good copy (or the defaults) stays.
  """
  use GenServer
  require Logger

  alias Udo.{Metadata, Repo}

  @row_id "site_variables"
  @key {__MODULE__, :values}
  @refresh_ms 60_000
  @name_max 60
  @content_value_max 5_000

  @defaults %{
    "company_name" => "GreasyChin",
    # Website address shown and shared on pages, like "bigshiftco.com" (nil = the server's host).
    "site_domain" => nil,
    "contact_phone" => nil,
    "contact_email" => nil,
    # Contact messages (Udo.Mailer.notify_admin/4): sent from sender_email (a Gmail; its
    # App Password is the GMAIL_APP_PASSWORD env var, never stored here) to notify_email.
    # Never shown on the site.
    "notify_email" => nil,
    "sender_email" => nil,
    "admin_phone" => nil,
    "callback_hours" => nil,
    # Route patterns ("/contact", "/store/:id") where the Talk to Jay button shows.
    "talk_to_jay_pages" => ["/contact"],
    # Content card: free variables, name => text (`content/1`).
    "content" => %{}
  }

  def keys, do: Map.keys(@defaults)

  @doc "All values, defaults filled in. In memory, no database call."
  def get, do: :persistent_term.get(@key, @defaults)

  @doc "The company name shown on every page."
  def company_name, do: get()["company_name"]

  @doc "The website address, like \"bigshiftco.com\" (not set = the server's own host)."
  def site_domain, do: site_domain(get())

  @doc "Same, from a map that `get/0` returned (so a page reads the settings once)."
  def site_domain(values) do
    case values["site_domain"] do
      domain when is_binary(domain) and domain != "" -> domain
      _ -> UdoWeb.Endpoint.host()
    end
  end

  @doc "The website's full address, like \"https://bigshiftco.com\" (not set = the server's own URL)."
  def site_url, do: site_url(get())

  @doc "Same, from a map that `get/0` returned."
  def site_url(values) do
    case values["site_domain"] do
      domain when is_binary(domain) and domain != "" -> "https://" <> domain
      _ -> UdoWeb.Endpoint.url()
    end
  end

  @doc "The Contact Us phone and email (nil when not set)."
  def contact, do: Map.take(get(), ["contact_phone", "contact_email"])

  @doc "Inbox that gets contact messages (nil = the sender Gmail)."
  def notify_email, do: get()["notify_email"]

  @doc "Gmail that sends contact messages (nil = not set up)."
  def sender_email, do: get()["sender_email"]

  @doc "Phone that gets the Talk to Jay texts (nil when not set: the widget is hidden)."
  def admin_phone, do: get()["admin_phone"]

  @doc "Talk to Jay call-back hours in DC time, like \"9-21\" (nil = always)."
  def callback_hours, do: get()["callback_hours"]

  @doc "Route patterns where the Talk to Jay button shows, like [\"/contact\", \"/store/:id\"]."
  def talk_to_jay_pages, do: get()["talk_to_jay_pages"] || []

  @doc "All Content variables, name => text."
  def content, do: get()["content"] || %{}

  @doc "One Content variable's text, like `content(\"home_tagline\")` (nil when not set)."
  def content(name), do: content()[name]

  @doc """
  Saves the /a/sitesettings form. Returns `{:ok, values}` or
  `{:error, %{key => reason}}`; nothing is saved when any value is wrong.
  Keys not given keep their value.
  """
  def update(params) when is_map(params) do
    with {:ok, values} <- parse(params),
         {:ok, row} <- save(values) do
      values = with_defaults(row.data)
      put_cache(values)
      {:ok, values}
    end
  end

  @doc "Form values → `{:ok, map}` or `{:error, %{key => reason}}`. Blank phone/email clears it."
  def parse(params) do
    {values, errors} =
      Enum.reduce(Map.take(params, keys()), {%{}, %{}}, fn {key, raw}, {values, errors} ->
        raw =
          if is_list(raw) or is_map(raw), do: raw, else: raw |> to_string() |> String.trim()

        case parse_value(key, raw) do
          {:ok, value} -> {Map.put(values, key, value), errors}
          {:error, reason} -> {values, Map.put(errors, key, reason)}
        end
      end)

    if errors == %{}, do: {:ok, values}, else: {:error, errors}
  end

  defp parse_value("company_name", ""), do: {:error, "enter a name"}

  defp parse_value("company_name", name) do
    if String.length(name) > @name_max,
      do: {:error, "max #{@name_max} characters"},
      else: {:ok, name}
  end

  # Checkbox list (a hidden "" comes along so an empty pick still arrives).
  defp parse_value("talk_to_jay_pages", pages) when is_list(pages) do
    pages = pages |> Enum.map(&to_string/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()

    if length(pages) <= 100 and
         Enum.all?(pages, &(String.starts_with?(&1, "/") and String.length(&1) <= 100)),
       do: {:ok, pages},
       else: {:error, "pick pages from the list"}
  end

  defp parse_value("talk_to_jay_pages", _not_a_list), do: {:error, "pick pages from the list"}

  # Content rows from the form: %{"0" => %{"name" => .., "value" => ..}, ...}. The whole map is
  # replaced on save, so a removed row is gone. Empty rows are skipped. Other entries (the hidden
  # "none" that makes an empty list still arrive) are ignored.
  defp parse_value("content", rows) when is_map(rows) do
    pairs =
      rows
      |> Enum.filter(fn {_i, row} -> is_map(row) end)
      |> Enum.sort_by(fn {i, _row} -> content_index(i) end)
      |> Enum.map(fn {_i, row} ->
        {String.trim(to_string(row["name"] || "")), String.trim(to_string(row["value"] || ""))}
      end)
      |> Enum.reject(&(&1 == {"", ""}))

    names = Enum.map(pairs, &elem(&1, 0))

    cond do
      Enum.any?(names, &(&1 == "")) ->
        {:error, "every value needs a name"}

      Enum.any?(names, &(not Regex.match?(~r/^[A-Za-z0-9_-]{1,#{@name_max}}$/, &1))) ->
        {:error, "names: letters, numbers, _ and - only (max #{@name_max})"}

      length(Enum.uniq(names)) != length(names) ->
        {:error, "each name can be used only once"}

      Enum.any?(pairs, fn {_, value} -> String.length(value) > @content_value_max end) ->
        {:error, "values: max #{@content_value_max} characters"}

      true ->
        {:ok, Map.new(pairs)}
    end
  end

  defp parse_value("content", _not_a_map), do: {:error, "fix the content rows"}

  defp parse_value(_key, ""), do: {:ok, nil}

  # "https://BigShiftCo.com/menu" -> "bigshiftco.com". Scheme off first, then cut at / ? #.
  defp parse_value("site_domain", raw) do
    domain =
      raw
      |> String.downcase()
      |> String.replace(~r/^https?:\/\//, "")
      |> String.split(["/", "?", "#"], parts: 2)
      |> hd()

    labels = String.split(domain, ".")

    if String.length(domain) <= 253 and length(labels) >= 2 and
         Enum.all?(labels, &Regex.match?(~r/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/, &1)),
       do: {:ok, domain},
       else: {:error, "enter a website address like bigshiftco.com"}
  end

  defp parse_value(key, phone) when key in ["contact_phone", "admin_phone"] do
    case Udo.ZoneInterest.parse_contact(phone) do
      {:phone, digits} -> {:ok, dashed(digits)}
      _ -> {:error, "enter a valid phone number"}
    end
  end

  defp parse_value(key, email) when key in ["contact_email", "notify_email", "sender_email"] do
    case Udo.ZoneInterest.parse_contact(email) do
      {:email, email} -> {:ok, email}
      _ -> {:error, "enter a valid email"}
    end
  end

  # "9-21": whole hours, start before end.
  defp parse_value("callback_hours", hours) do
    with [_, from, to] <- Regex.run(~r/^(\d{1,2})\s*-\s*(\d{1,2})$/, hours),
         {from, to} = {String.to_integer(from), String.to_integer(to)},
         true <- from < to and to <= 24 do
      {:ok, "#{from}-#{to}"}
    else
      _ -> {:error, "use start-end hours, like 9-21"}
    end
  end

  defp content_index(i) do
    case Integer.parse(to_string(i)) do
      {n, ""} -> n
      _ -> -1
    end
  end

  # Phones saved as 202-555-0147 (US numbers, a leading 1 dropped); other numbers as typed.
  defp dashed(digits) do
    case String.replace(digits, "+", "") do
      <<"1", rest::binary-size(10)>> -> dashed(rest)
      <<a::binary-size(3), b::binary-size(3), c::binary-size(4)>> -> "#{a}-#{b}-#{c}"
      _ -> digits
    end
  end

  defp save(values) do
    case Repo.get(Metadata, @row_id) do
      nil ->
        %Metadata{}
        |> Metadata.changeset(%{id: @row_id, type: @row_id, data: values})
        |> Repo.insert()

      row ->
        row |> Metadata.changeset(%{data: Map.merge(row.data || %{}, values)}) |> Repo.update()
    end
  end

  defp with_defaults(data) do
    data = data || %{}
    Map.new(@defaults, fn {key, default} -> {key, Map.get(data, key, default)} end)
  end

  ## Checkout switches
  #
  # "Pause checkout" and "Also stop day-5 charges" (`Udo.Payments.Tax`). Kept in the same row
  # (`checkout_paused` / `day5_stopped`, each `%{"at", "by"}` or absent), but read fresh from the
  # database, never from the 1-minute copy: a pause must stop every server at once.

  # "Auto-pay workers" (`worker_autopay`, Udo.Payments.Payouts) is a switch too: OFF means every
  # finished job's pay waits for an admin's Approve.
  # "Strict tax check" (`tax_check_strict`, Udo.Payments.Checkout): ON means an app build that
  # doesn't send the tax it showed must update (426). OFF until new IC/AC builds send it.
  @switches ~w(checkout_paused day5_stopped worker_autopay tax_check_strict)

  @doc "`%{\"checkout_paused\" => %{\"at\", \"by\"} | nil, \"day5_stopped\" => ...}`, from the database."
  def switches do
    data = (Repo.get(Metadata, @row_id) || %{data: %{}}).data || %{}
    Map.new(@switches, &{&1, data[&1]})
  end

  ## Payout settings (Udo.Payments.Payouts)
  #
  # Whole numbers in the same row, read fresh like the switches (a change applies to the next
  # finished job on every server). Absent = 0 = off. Only Payouts writes them (it logs every
  # change in money_events).

  @payout_numbers %{"payout_hold_hours" => 0..720, "new_worker_held_jobs" => 0..50}

  @doc "`%{autopay: bool, hold_hours: n, trial_jobs: n}`, from the database."
  def payout_settings do
    data = (Repo.get(Metadata, @row_id) || %{data: %{}}).data || %{}

    %{autopay: data["worker_autopay"] != nil, hold_hours: whole(data["payout_hold_hours"]),
      trial_jobs: whole(data["new_worker_held_jobs"])}
  end

  defp whole(n) when is_integer(n) and n >= 0, do: n
  defp whole(_), do: 0

  @doc "Checks a payout number from the form: `{:ok, n}` or `{:error, reason}`."
  def parse_payout_number(key, raw) when is_map_key(@payout_numbers, key) do
    range = @payout_numbers[key]

    case Integer.parse(String.trim(to_string(raw))) do
      {n, ""} -> if n in range, do: {:ok, n}, else: {:error, "a whole number from #{range.first} to #{range.last}"}
      _ -> {:error, "a whole number from #{range.first} to #{range.last}"}
    end
  end

  @doc "Saves one payout number. One atomic write: never overwrites the other values."
  def put_payout_number(key, n) when is_map_key(@payout_numbers, key) and is_integer(n) do
    put_key(key, n)
  end

  ## Selfie mode (Udo.Orders.Selfie, /a/selfie)
  #
  # When workers must take a selfie to go online: "off" | "first_time" | "every_time", saved as
  # `%{"mode", "at", "by"}`. Read fresh like the switches: a change applies on every server at once.

  @selfie_modes ~w(off first_time every_time)

  @doc "`%{\"mode\" => mode, \"at\" => iso | nil, \"by\" => admin_id | nil}`, from the database."
  def selfie_mode do
    data = (Repo.get(Metadata, @row_id) || %{data: %{}}).data || %{}

    case data["selfie_mode"] do
      %{"mode" => mode} = saved when mode in @selfie_modes -> saved
      _ -> %{"mode" => "off", "at" => nil, "by" => nil}
    end
  end

  @doc "Saves the selfie mode (with who and when). One atomic write: never overwrites the other values."
  def put_selfie_mode(mode, admin_id) when mode in @selfie_modes do
    put_key("selfie_mode", %{"mode" => mode, "at" => DateTime.utc_now() |> DateTime.to_iso8601(), "by" => to_string(admin_id)})
  end

  @doc "Turns a switch on (with who and when) or off. One atomic write: never overwrites the other values."
  def put_switch(key, on?, admin_id) when key in @switches do
    value =
      if on?,
        do: %{"at" => DateTime.utc_now() |> DateTime.to_iso8601(), "by" => to_string(admin_id)}

    put_key(key, value)
  end

  defp put_key(key, value) do
    Repo.query!(
      """
      INSERT INTO metadata (id, type, data, inserted_at, updated_at)
      VALUES ($1, $1, jsonb_build_object($2::text, $3::jsonb), now(), now())
      ON CONFLICT (id) DO UPDATE SET data = coalesce(metadata.data, '{}'::jsonb) || jsonb_build_object($2::text, $3::jsonb),
        updated_at = now()
      """,
      [@row_id, key, value]
    )

    :ok
  end

  @doc false
  # Tests: back to the defaults (the saved row is rolled back, the copy isn't).
  def clear_cache, do: :persistent_term.erase(@key)

  # Writing a persistent_term is slow-ish for the whole VM, so only when it changed.
  defp put_cache(values) do
    if get() != values, do: :persistent_term.put(@key, values)
    :ok
  end

  # ── In-memory copy refresher ──

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    # Off in tests: there the copy is only filled by update/1.
    if Application.get_env(:udo, :site_variables_refresh, true), do: send(self(), :load)
    {:ok, nil}
  end

  @impl true
  def handle_info(:load, state) do
    load()
    Process.send_after(self(), :load, @refresh_ms)
    {:noreply, state}
  end

  defp load do
    case Repo.get(Metadata, @row_id) do
      nil -> put_cache(@defaults)
      row -> put_cache(with_defaults(row.data))
    end
  rescue
    error ->
      Logger.warning(
        "[site_variables] load failed, keeping last copy: #{Exception.message(error)}"
      )
  end
end
