defmodule Udo.Calls do
  @moduledoc """
  Restaurant call log (/a/calls and /api/v1/a/calls). One `Udo.Call` row per restaurant:
  status, priority, tags, follow-up date, call count and a comment history.

  The page and the API both go through here, so the rules are the same in both:
  - "Call back" needs a follow-up date; any other open status may have one too.
  - Closed statuses (not interested, wrong number, do not call) and "Signed up" clear it.
  - Comments are only added (newest first), never overwritten. Each one keeps who wrote it.
  - Delete is soft (`deleted_at`), so it can be undone.
  - A phone already in `calls` or `leads` is a warning (`phone_matches/2`), never a block.

  Times are stored in UTC. The page shows them in America/New_York (`to_ny/1`), and the
  follow-up presets ("Tomorrow 10am") are worked out in New York time.
  """
  import Ecto.Query

  alias Udo.{Call, Lead, Repo}
  alias Udo.Admin.AdminProfile

  @tz "America/New_York"
  @per_page 50
  @max_per_page 200
  @comment_max 2_000

  # Sort key => default direction. The first is the default sort.
  @sorts [
    {"last_called", :desc},
    {"follow_up", :asc},
    {"priority", :asc},
    {"name", :asc},
    {"city", :asc},
    {"status", :asc},
    {"added", :desc}
  ]

  @presets [
    {"later_today", "Later today"},
    {"tomorrow_10am", "Tomorrow 10am"},
    {"in_3_days", "In 3 days"},
    {"next_week", "Next week"}
  ]

  def per_page, do: @per_page
  def sorts, do: Enum.map(@sorts, &elem(&1, 0))
  def default_sort, do: @sorts |> hd() |> elem(0)
  def default_dir(sort), do: Enum.find_value(@sorts, :desc, fn {k, d} -> k == sort && d end)
  def presets, do: @presets

  # ---------------------------------------------------------------------------
  # Reading
  # ---------------------------------------------------------------------------

  @doc """
  One page of calls and the total that match. `filters` (string keys, as in the URL):
  "status", "priority", "tag", "city", "q" (searches name, contact, phone, city, state, zip and comments) and "deleted" ("1" = only deleted rows).
  Every status shows; only deleted rows are left out (unless "deleted" is "1").
  `sort` is `{key, :asc | :desc}` with a key from `sorts/0`. `opts`: `page:`, `per_page:`.
  Returns `{rows, total}`.
  """
  def list(filters \\ %{}, sort \\ nil, opts \\ []) do
    page = max(opts[:page] || 1, 1)
    per = opts[:per_page] |> Kernel.||(@per_page) |> max(1) |> min(@max_per_page)
    query = filtered(filters)

    rows =
      query
      |> sorted(sort || {default_sort(), default_dir(default_sort())})
      |> limit(^per)
      |> offset(^((page - 1) * per))
      |> Repo.all()

    {rows, Repo.aggregate(query, :count)}
  end

  defp filtered(filters) do
    filters = Map.new(filters, fn {k, v} -> {to_string(k), v} end)
    status = blank_to_nil(filters["status"])

    Call
    |> deleted_filter(filters["deleted"] in ["1", "true", true])
    |> where_eq(:status, status)
    |> where_eq(:priority, blank_to_nil(filters["priority"]))
    |> tag_filter(blank_to_nil(filters["tag"]))
    |> city_filter(blank_to_nil(filters["city"]))
    |> search(blank_to_nil(filters["q"]))
  end

  defp deleted_filter(q, true), do: where(q, [c], not is_nil(c.deleted_at))
  defp deleted_filter(q, false), do: where(q, [c], is_nil(c.deleted_at))

  defp where_eq(q, _field, nil), do: q
  defp where_eq(q, field, value), do: where(q, [c], field(c, ^field) == ^value)

  defp tag_filter(q, nil), do: q
  defp tag_filter(q, tag), do: where(q, [c], ^tag in c.tags)

  defp city_filter(q, nil), do: q
  defp city_filter(q, city), do: where(q, [c], ilike(c.city, ^like_escape(String.trim(city))))

  defp search(q, nil), do: q

  # Matches restaurant, contact, city, state, zip and comment text. Digits also match the phone
  # (so "(202) 555-0147" finds 2025550147).
  defp search(q, text) do
    like = "%" <> like_escape(String.trim(text)) <> "%"

    text_match =
      dynamic(
        [c],
        ilike(c.restaurant_name, ^like) or ilike(c.contact_name, ^like) or
          ilike(c.city, ^like) or ilike(c.state, ^like) or ilike(c.zip, ^like) or
          fragment(
            "EXISTS (SELECT 1 FROM jsonb_array_elements(?) e WHERE e->>'text' ILIKE ?)",
            c.comments,
            ^like
          )
      )

    match =
      case String.replace(text, ~r/\D/, "") do
        "" -> text_match
        digits -> dynamic([c], ^text_match or ilike(c.phone, ^"%#{digits}%"))
      end

    where(q, ^match)
  end

  defp like_escape(s), do: String.replace(s, ~r/([\\%_])/, "\\\\\\1")

  # Nulls last either way, newest first as the tie-break.
  defp sorted(q, {key, dir}) do
    dir = if dir in [:asc, :desc], do: dir, else: default_dir(key)
    nulls = if dir == :asc, do: :asc_nulls_last, else: :desc_nulls_last

    q
    |> sort_by(key, dir, nulls)
    |> order_by([c], desc: c.inserted_at, asc: c.id)
  end

  defp sort_by(q, "follow_up", _dir, nulls), do: order_by(q, [c], [{^nulls, c.follow_up_at}])

  defp sort_by(q, "name", dir, _),
    do: order_by(q, [c], [{^dir, fragment("lower(?)", c.restaurant_name)}])

  defp sort_by(q, "city", _dir, nulls),
    do: order_by(q, [c], [{^nulls, fragment("lower(?)", c.city)}])

  defp sort_by(q, "added", dir, _), do: order_by(q, [c], [{^dir, c.inserted_at}])

  defp sort_by(q, "priority", dir, _),
    do:
      order_by(q, [c], [
        {^dir, fragment("CASE ? WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END", c.priority)}
      ])

  # In the order of Call.statuses/0 (new → do not call), not A–Z.
  defp sort_by(q, "status", dir, _),
    do:
      order_by(q, [c], [
        {^dir, fragment("array_position(?::text[], ?)", ^Call.status_keys(), c.status)}
      ])

  defp sort_by(q, _last_called, _dir, nulls), do: order_by(q, [c], [{^nulls, c.last_called_at}])

  def get!(id), do: Repo.get!(Call, id)

  @doc "`{:ok, call}` or `{:error, :not_found}` (also for an id that isn't a UUID)."
  def fetch(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Call{} = call <- Repo.get(Call, uuid) do
      {:ok, call}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Rows with a follow-up date (not deleted), by date, in three groups:
  overdue (before `now`), today (from now to midnight in New York) and upcoming.
  """
  def due_follow_ups(now \\ DateTime.utc_now()) do
    end_of_today = end_of_ny_day(now)

    rows =
      Repo.all(
        from c in Call,
          where: is_nil(c.deleted_at) and not is_nil(c.follow_up_at),
          order_by: [asc: c.follow_up_at, asc: c.id]
      )

    {overdue, rest} = Enum.split_with(rows, &(DateTime.compare(&1.follow_up_at, now) == :lt))

    {today, upcoming} =
      Enum.split_with(rest, &(DateTime.compare(&1.follow_up_at, end_of_today) == :lt))

    %{overdue: overdue, today: today, upcoming: upcoming}
  end

  @doc "How many follow-ups are due by the end of today in New York (overdue + today)."
  def follow_up_count(now \\ DateTime.utc_now()) do
    end_of_today = end_of_ny_day(now)

    Repo.aggregate(
      from(c in Call, where: is_nil(c.deleted_at) and c.follow_up_at < ^end_of_today),
      :count
    )
  end

  @doc """
  Other calls (not deleted) and leads with the same phone, as `%{type, id, name}`.
  Used to warn about a duplicate; it never blocks a save. `except_id` skips this call.
  """
  def phone_matches(phone, except_id \\ nil) do
    case Udo.Leads.phone_digits(phone || "") do
      nil ->
        []

      digits ->
        calls =
          from(c in Call,
            where: c.phone == ^digits and is_nil(c.deleted_at),
            select: %{type: "call", id: c.id, name: c.restaurant_name},
            limit: 5
          )
          |> then(fn q -> if except_id, do: where(q, [c], c.id != ^except_id), else: q end)
          |> Repo.all()

        leads =
          Repo.all(
            from l in Lead,
              where: l.phone == ^digits,
              select: %{type: "lead", id: l.id, name: l.name},
              limit: 5
          )

        calls ++ leads
    end
  end

  # ---------------------------------------------------------------------------
  # Writing
  # ---------------------------------------------------------------------------

  @doc """
  Adds a restaurant. `attrs` are Udo.Call fields (string keys), plus an optional "comment"
  that becomes the first entry in the history.
  """
  def create(attrs, admin) do
    %Call{}
    |> Call.changeset(attrs)
    |> put_comment([], attrs, admin)
    |> Repo.insert()
  end

  def update(%Call{} = call, attrs), do: call |> Call.changeset(attrs) |> Repo.update()

  def soft_delete(%Call{} = call),
    do: call |> Ecto.Changeset.change(deleted_at: DateTime.utc_now()) |> Repo.update()

  def restore(%Call{} = call), do: call |> Ecto.Changeset.change(deleted_at: nil) |> Repo.update()

  @doc """
  Logs one phone call, in one save: call count + 1, last called = now, and any of
  "status", "priority", "tags", "follow_up_at" and "comment" in `attrs`.
  """
  def log_call(%Call{} = call, attrs, admin) do
    locked(call, fn fresh ->
      fresh
      |> Call.changeset(Map.take(stringify(attrs), ~w(status priority tags follow_up_at)))
      |> Ecto.Changeset.change(
        call_count: fresh.call_count + 1,
        last_called_at: DateTime.utc_now()
      )
      |> put_comment(fresh.comments, attrs, admin)
    end)
  end

  @doc "Adds a comment to the front of the history. Blank text is refused."
  def add_comment(%Call{} = call, text, admin) do
    if blank?(text) do
      {:error, :blank}
    else
      locked(call, fn fresh ->
        fresh
        |> Ecto.Changeset.change()
        |> put_comment(fresh.comments, %{"comment" => text}, admin)
      end)
    end
  end

  @doc """
  The Edit modal's comment box: changes the text of the newest comment, keeping who wrote it
  and when. `expected_at` is the newest comment's "at" when the modal opened; if a newer one
  came in since, the text is added as a new comment so nobody's comment is overwritten.
  No comments yet → adds one. Blank or unchanged text changes nothing.
  """
  def edit_latest_comment(%Call{} = call, text, expected_at, admin) do
    locked(call, fn fresh ->
      cs = Ecto.Changeset.change(fresh)

      case fresh.comments || [] do
        [%{"at" => ^expected_at} = latest | rest] ->
          new_text =
            if blank?(text), do: nil, else: text |> String.trim() |> String.slice(0, @comment_max)

          if new_text in [nil, latest["text"]] do
            cs
          else
            edited =
              Map.merge(latest, %{
                "text" => new_text,
                "edited_at" => DateTime.utc_now() |> DateTime.to_iso8601()
              })

            Ecto.Changeset.put_change(cs, :comments, [edited | rest])
          end

        existing ->
          put_comment(cs, existing, %{"comment" => text}, admin)
      end
    end)
  end

  # Reads the row FOR UPDATE, so two saves at once can't drop each other's comments.
  defp locked(%Call{id: id}, build) do
    Repo.transaction(fn ->
      fresh = Repo.one!(from c in Call, where: c.id == ^id, lock: "FOR UPDATE")

      case Repo.update(build.(fresh)) do
        {:ok, call} -> call
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  defp put_comment(cs, existing, attrs, admin) do
    text = attrs["comment"] || attrs[:comment]

    if blank?(text),
      do: cs,
      else:
        Ecto.Changeset.put_change(cs, :comments, [comment_entry(text, admin) | existing || []])
  end

  defp comment_entry(text, admin) do
    %{
      "at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "by" => admin && to_string(admin.id),
      "by_name" => admin_name(admin),
      "text" => text |> String.trim() |> String.slice(0, @comment_max)
    }
  end

  @doc "The name saved on a comment: the admin's profile name, else first name, else \"Admin\"."
  def admin_name(nil), do: "Admin"

  def admin_name(admin) do
    case Repo.get(AdminProfile, admin.id) do
      %{name: name, first_name: first} ->
        Enum.find([name, first], "Admin", &(not blank?(&1))) |> String.trim()

      nil ->
        "Admin"
    end
  end

  # ---------------------------------------------------------------------------
  # New York time
  # ---------------------------------------------------------------------------

  def to_ny(nil), do: nil
  def to_ny(%DateTime{} = dt), do: DateTime.shift_zone!(dt, @tz)

  @doc "A follow-up preset (see `presets/0`) as a UTC time, worked out in New York time."
  def preset(key, now \\ DateTime.utc_now())

  # 3 hours from now, rounded up to the quarter hour.
  def preset("later_today", now) do
    t = DateTime.add(now, 3 * 3600, :second)
    rem = rem(t.minute, 15) * 60 + t.second

    t
    |> DateTime.add(if(rem == 0, do: 0, else: 900 - rem), :second)
    |> Map.put(:microsecond, {0, 6})
  end

  def preset("tomorrow_10am", now), do: ny_day_at(now, 1)
  def preset("in_3_days", now), do: ny_day_at(now, 3)
  def preset("next_week", now), do: ny_day_at(now, 7)
  def preset(_, _now), do: nil

  defp ny_day_at(now, days) do
    now |> to_ny() |> DateTime.to_date() |> Date.add(days) |> ny_to_utc(~T[10:00:00])
  end

  @doc ~S|A "2026-10-16T14:30" from a datetime-local input, read as New York time, in UTC.|
  def ny_local_to_utc(text) when is_binary(text) do
    text = if String.length(text) == 16, do: text <> ":00", else: text

    case NaiveDateTime.from_iso8601(text) do
      {:ok, naive} -> ny_to_utc(NaiveDateTime.to_date(naive), NaiveDateTime.to_time(naive))
      _ -> nil
    end
  end

  def ny_local_to_utc(_), do: nil

  # The clocks-change hour: an ambiguous time takes the first, a skipped one the later.
  defp ny_to_utc(date, time) do
    dt =
      case DateTime.new(date, time, @tz) do
        {:ok, dt} -> dt
        {:ambiguous, first, _} -> first
        {:gap, _, later} -> later
      end

    dt |> DateTime.shift_zone!("Etc/UTC") |> Map.put(:microsecond, {0, 6})
  end

  defp end_of_ny_day(now),
    do: now |> to_ny() |> DateTime.to_date() |> Date.add(1) |> ny_to_utc(~T[00:00:00])

  defp stringify(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

  defp blank?(s), do: s in [nil, ""] or (is_binary(s) and String.trim(s) == "")
  defp blank_to_nil(s), do: if(blank?(s), do: nil, else: s)
end
