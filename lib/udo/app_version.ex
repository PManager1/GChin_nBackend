defmodule Udo.AppVersion do
  @moduledoc """
  "App updates - Min Version": the force-update settings for the 4 apps
  (ic = iOS customer, ip = iOS pro, ac = Android customer, ap = Android pro),
  and a count of which app versions people launch.

  Both live in the `metadata` table, no table of their own:

    * type "force_update": one row, `data` holds the min versions, store links
      and the blocker screen text. Edited on /admin.
    * type "app_versions_seen": one row with a fixed id, `data` is
      %{"ic" => %{"1.2.0" => %{"count" => 12, "last_seen" => "2026-10-09T..."}}}.
      The apps add to it on launch via GET /api/v1/app-version?app=ic&v=1.2.0&launch=1.

  Versions are compared piece by piece as numbers, a missing piece counts as 0,
  so "1.0" == "1.0.0" and "1.10" > "1.9". The 4 apps use the same rule.
  """
  import Ecto.Query, warn: false

  alias Udo.{Metadata, Repo}

  @type_name "force_update"
  @seen_type "app_versions_seen"
  @seen_id "app_versions_seen"

  @apps ~w(ic ip ac ap)
  @version_re ~r/\A\d{1,6}(\.\d{1,6}){0,2}\z/

  @default_title "Update required"
  @max_title 60
  @max_message 300

  @message_keys ~w(customer_update_title customer_update_message pro_update_title pro_update_message)

  def apps, do: @apps
  def max_title, do: @max_title
  def max_message, do: @max_message
  def default_title, do: @default_title

  def default_message,
    do: "A new version of #{Udo.SiteVariables.company_name()} is available. Please update to keep using the app."

  @doc """
  All settings, with defaults filled in: `<app>_min_version` ("0.0.0" blocks no one),
  `<app>_store_url` (falls back to the store URLs in :app_config) and the
  customer/pro title and message (fall back to the default text).
  """
  def get do
    data = settings_data()
    app_config = Application.get_env(:udo, :app_config, [])

    versions = Map.new(@apps, &{"#{&1}_min_version", present(data["#{&1}_min_version"]) || "0.0.0"})

    urls =
      Map.new(@apps, fn app ->
        fallback = if app in ~w(ic ip), do: app_config[:ios_app_store_url], else: app_config[:android_play_store_url]
        {"#{app}_store_url", present(data["#{app}_store_url"]) || present(fallback)}
      end)

    messages =
      Map.new(@message_keys, fn key ->
        default = if String.ends_with?(key, "_title"), do: @default_title, else: default_message()
        {key, present(data[key]) || default}
      end)

    versions |> Map.merge(urls) |> Map.merge(messages)
  end

  @doc """
  Saves the given keys (string keys, any subset). A blank min version keeps the
  old value; a blank store link or message goes back to the default.
  Returns {:ok, settings} or {:error, %{key => reason}}.
  """
  def update(params) when is_map(params) do
    params = Map.take(params, editable_keys())

    case errors(params) do
      errors when map_size(errors) > 0 ->
        {:error, errors}

      _ ->
        changes =
          params
          |> Enum.map(fn {k, v} -> {k, String.trim(to_string(v || ""))} end)
          |> Enum.reject(fn {k, v} -> String.ends_with?(k, "_min_version") and v == "" end)
          |> Map.new()

        result =
          case current_row() do
            nil ->
              %Metadata{}
              |> Metadata.changeset(%{id: Metadata.new_id(), type: @type_name, data: changes})
              |> Repo.insert()

            row ->
              row
              |> Metadata.changeset(%{data: Map.merge(row.data || %{}, changes)})
              |> Repo.update()
          end

        with {:ok, _} <- result, do: {:ok, get()}
    end
  end

  defp editable_keys do
    Enum.flat_map(@apps, &["#{&1}_min_version", "#{&1}_store_url"]) ++ @message_keys
  end

  @doc "Problems with the given form values, as %{key => reason}. Empty map when all is fine."
  def errors(params) do
    Enum.reduce(params, %{}, fn {key, value}, errors ->
      value = String.trim(to_string(value || ""))

      error =
        cond do
          value == "" -> nil
          String.ends_with?(key, "_min_version") and not valid_version?(value) -> "use numbers like 1.2.0"
          String.ends_with?(key, "_store_url") and not String.starts_with?(value, "https://") -> "must start with https://"
          String.ends_with?(key, "_title") and String.length(value) > @max_title -> "max #{@max_title} characters"
          String.ends_with?(key, "_message") and String.length(value) > @max_message -> "max #{@max_message} characters"
          true -> nil
        end

      if error, do: Map.put(errors, key, error), else: errors
    end)
  end

  @doc "True for strings like \"1\", \"1.2\" or \"1.2.0\"."
  def valid_version?(v) when is_binary(v), do: Regex.match?(@version_re, v)
  def valid_version?(_), do: false

  @doc "Compares two versions piece by piece as numbers. Returns :lt, :eq or :gt."
  def compare(a, b) do
    {pa, pb} = {pieces(a), pieces(b)}
    len = max(length(pa), length(pb))
    pad = fn list -> list ++ List.duplicate(0, len - length(list)) end

    case {pad.(pa), pad.(pb)} do
      {x, x} -> :eq
      {x, y} when x < y -> :lt
      _ -> :gt
    end
  end

  @doc "True when `version` is below `min`, i.e. the app would be blocked."
  def blocked?(version, min), do: compare(version, min) == :lt

  defp pieces(v) do
    (v || "")
    |> to_string()
    |> String.split(".")
    |> Enum.map(fn piece ->
      case Integer.parse(piece) do
        {n, ""} -> n
        _ -> 0
      end
    end)
  end

  # ── Versions people launch ──

  @doc """
  Adds one launch for `app` at `version`. Ignores unknown apps and junk versions.
  One atomic UPDATE, so launches at the same moment don't lose a count.
  """
  def record_seen(app, version) when app in @apps and is_binary(version) do
    if valid_version?(version) do
      ensure_seen_row()
      now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

      Repo.query(
        """
        UPDATE metadata
        SET data = jsonb_set(
              jsonb_set(coalesce(data, '{}'::jsonb), $1::text[], coalesce(data -> $2, '{}'::jsonb)),
              $3::text[],
              jsonb_build_object('count', coalesce((data #>> $4::text[])::int, 0) + 1, 'last_seen', $5::text)
            ),
            updated_at = now()
        WHERE id = $6
        """,
        [[app], app, [app, version], [app, version, "count"], now, @seen_id]
      )
    else
      {:error, :invalid_version}
    end
  end

  def record_seen(_app, _version), do: {:error, :invalid_app}

  @doc """
  Launches per app: %{"ic" => [%{version, count, last_seen}, ...]}, newest version first.
  `last_seen` is a DateTime or nil.
  """
  def seen do
    data =
      case Repo.get(Metadata, @seen_id) do
        nil -> %{}
        row -> row.data || %{}
      end

    Map.new(@apps, fn app ->
      rows =
        for {version, info} <- Map.get(data, app, %{}), is_map(info) do
          %{version: version, count: info["count"] || 0, last_seen: parse_time(info["last_seen"])}
        end
        |> Enum.sort(fn a, b -> compare(a.version, b.version) != :lt end)

      {app, rows}
    end)
  end

  @doc """
  Launches of versions below `min` for `app`, counting only versions seen in the
  last `days` days (people who stopped using an old build don't count).
  """
  def opens_below(app, min, days \\ 30) do
    since = DateTime.add(DateTime.utc_now(), -days * 86_400, :second)

    seen()
    |> Map.get(app, [])
    |> Enum.filter(&(blocked?(&1.version, min) and &1.last_seen && DateTime.compare(&1.last_seen, since) != :lt))
    |> Enum.map(& &1.count)
    |> Enum.sum()
  end

  @doc "True when someone has launched `version` (or newer) of `app`."
  def seen_at_least?(app, version) do
    seen() |> Map.get(app, []) |> Enum.any?(&(compare(&1.version, version) != :lt))
  end

  # ── Private ──

  defp ensure_seen_row do
    %Metadata{}
    |> Metadata.changeset(%{id: @seen_id, type: @seen_type, data: %{}})
    |> Repo.insert(on_conflict: :nothing, conflict_target: :id)
  end

  defp settings_data do
    case current_row() do
      nil -> %{}
      row -> row.data || %{}
    end
  end

  defp current_row do
    from(m in Metadata, where: m.type == @type_name, order_by: [desc: m.updated_at], limit: 1)
    |> Repo.one()
  end

  defp parse_time(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp parse_time(_), do: nil

  defp present(value) when is_binary(value), do: if(String.trim(value) == "", do: nil, else: String.trim(value))
  defp present(_), do: nil
end
