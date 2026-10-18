defmodule Udo.Orders.Selfie do
  @moduledoc """
  Worker selfies: a worker (IP/AP) takes a front-camera selfie before going online, so we
  know who is working. When it's needed:

    * the mode on /a/selfie (`Udo.SiteVariables.selfie_mode/0`): "off", "first_time" (until
      their first accepted selfie) or "every_time" (one fresh selfie per offline → online), and
    * an admin's "Ask for selfie" or "Reject" on /a/selfie (until the next selfie).

  Until then `POST /worker/online` answers 409 `selfie_required` and the offers lobby refuses
  the join (UdoWeb.OrderChannel). An admin request takes an online worker offline right away;
  a worker busy with an order stays online until it leaves them (`after_order_left/1`).

  The photo is in the private R2 bucket (the delivery-photo one), one folder per worker:
  `Selfie/<user_id>/<ms>-<hex>.jpg`. The profile (`profiles.verification_photos`, next to the
  ID photos front/left/right, which are never touched) keeps only the file names of the newest
  30, plus the pending request:

      "selfies" => [%{"key", "at", "used"?, "rejected_by"?, "rejected_at"?, "reject_note"?}]  (newest first)
      "selfie_requested_at", "selfie_requested_by"

  Older selfies stay as files in the worker's folder (`older/2`). Files older than a year are
  deleted once a day (`purge_old/1`, Udo.Picking.Sweeper), and all of them with the account
  (`delete_all/1`).
  """
  import Ecto.Query

  require Logger

  alias Udo.Admin.AdminProfile
  alias Udo.Repo
  alias Udo.Upload.UploadImage

  @folder "Selfie"
  @keep 30
  # "Every time": the selfie must be this fresh when they tap Go online.
  @fresh_s 600
  @rate_limit 5
  @rate_window_s 3_600
  @retention_days 365
  @image_types ~w(image/jpeg image/png image/heic image/heif image/webp)
  @max_bytes 10_000_000
  @note_max 200

  def keep, do: @keep

  @doc "The private bucket the files go in (nil = not set: uploads are refused)."
  def bucket do
    case UploadImage.delivery_bucket() do
      b when is_binary(b) and b != "" -> b
      _ -> nil
    end
  end

  ## Mode

  def mode, do: Udo.SiteVariables.selfie_mode()["mode"]

  def put_mode(mode, admin_id), do: Udo.SiteVariables.put_selfie_mode(mode, admin_id)

  ## Reading

  @doc """
  The worker's selfie state (only the selfie keys are read, never the ID photos):
  `%{selfies: [entry], requested_at: DateTime | nil, requested_by: id | nil}`.
  """
  def state(user_id) do
    from(p in AdminProfile, where: p.id == ^user_id, select: ^state_select())
    |> Repo.one()
    |> to_state()
  end

  defp state_select do
    %{
      selfies: dynamic([p], fragment("?->'selfies'", p.verification_photos)),
      requested_at: dynamic([p], fragment("?->>'selfie_requested_at'", p.verification_photos)),
      requested_by: dynamic([p], fragment("?->>'selfie_requested_by'", p.verification_photos))
    }
  end

  defp to_state(nil), do: %{selfies: [], requested_at: nil, requested_by: nil}

  defp to_state(row),
    do: %{selfies: List.wrap(row.selfies), requested_at: parse_time(row.requested_at), requested_by: row.requested_by}

  @doc """
  Why the worker needs a selfie now (`"requested"`, `"first_time"`, `"every_time"`), or nil.

  `:going_online` is the Go online tap (offline → online). `:reconnect` is a worker who is
  already online (the app rejoined after a dropped connection): only a pending request or a
  missing first selfie stops it; "every_time" never asks again mid-shift.
  """
  def needed(user_id, phase \\ :going_online, now \\ DateTime.utc_now()) do
    st = state(user_id)
    mode = mode()

    cond do
      st.requested_at != nil -> "requested"
      mode == "first_time" and not Enum.any?(st.selfies, &accepted?/1) -> "first_time"
      phase == :going_online and mode == "every_time" and not fresh?(List.first(st.selfies), now) -> "every_time"
      true -> nil
    end
  end

  defp accepted?(entry), do: is_map(entry) and is_nil(entry["rejected_at"])

  defp fresh?(entry, now) do
    accepted?(entry) and entry["used"] != true and
      case parse_time(entry["at"]) do
        nil -> false
        at -> DateTime.diff(now, at) <= @fresh_s
      end
  end

  ## Worker: the upload

  @doc """
  Saves a selfie from `POST /worker/selfie`: the file goes to `Selfie/<user_id>/`, its name to
  the front of the profile list (newest #{@keep} kept), and a pending request is cleared.
  `:ok` or `{:error, :rate_limited | :not_configured | :not_an_image | :unsupported_type | :too_large | ...}`.
  """
  def save(user_id, upload, now \\ DateTime.utc_now()) do
    with :ok <- UploadImage.check_file(upload, allowed_types: @image_types, max_bytes: @max_bytes),
         bucket when is_binary(bucket) <- bucket() || {:error, :not_configured},
         :ok <- check_rate(state(user_id).selfies, now),
         key = UploadImage.build_key(upload.filename || "selfie.jpg", "#{@folder}/#{user_id}"),
         {:ok, bytes} <- File.read(upload.path),
         :ok <- UploadImage.put_private(bucket, key, bytes, upload.content_type) do
      locked_update(user_id, fn st ->
        entry = %{"key" => key, "at" => iso(now)}

        %{"selfies" => Enum.take([entry | st.selfies], @keep), "selfie_requested_at" => nil, "selfie_requested_by" => nil}
      end)
    end
  end

  defp check_rate(selfies, now) do
    recent =
      Enum.count(selfies, fn entry ->
        case parse_time(entry["at"]) do
          nil -> false
          at -> DateTime.diff(now, at) < @rate_window_s
        end
      end)

    if recent >= @rate_limit, do: {:error, :rate_limited}, else: :ok
  end

  @doc "Every time mode: the newest selfie was spent on this go-online, so the next one needs a new one."
  def mark_used(user_id) do
    locked_update(user_id, fn
      %{selfies: [newest | rest]} -> %{"selfies" => [Map.put(newest, "used", true) | rest]}
      _ -> %{}
    end)
  end

  ## Admin: ask, reject

  @doc """
  "Ask for selfie": the worker needs a new selfie before they can be online. A worker who isn't
  busy goes offline now; a busy one when their order leaves them (`after_order_left/1`).
  """
  def request(user_id, admin_id, now \\ DateTime.utc_now()) do
    with :ok <- locked_update(user_id, fn _st -> request_patch(admin_id, now) end) do
      require_now(user_id)
    end
  end

  @doc "Marks the newest selfie as rejected (who, when, why), then asks for a new one like `request/3`."
  def reject(user_id, admin_id, note, now \\ DateTime.utc_now()) do
    note = note |> to_string() |> String.trim() |> String.slice(0, @note_max)

    with :ok <-
           locked_update(user_id, fn st ->
             selfies =
               case st.selfies do
                 [newest | rest] ->
                   rejected = Map.merge(newest, %{"rejected_by" => to_string(admin_id), "rejected_at" => iso(now), "reject_note" => note})
                   [rejected | rest]

                 [] ->
                   []
               end

             Map.put(request_patch(admin_id, now), "selfies", selfies)
           end) do
      require_now(user_id)
    end
  end

  defp request_patch(admin_id, now),
    do: %{"selfie_requested_at" => iso(now), "selfie_requested_by" => to_string(admin_id)}

  defp require_now(user_id) do
    if not Udo.Orders.busy?(user_id) do
      :ok = Udo.Orders.set_online(user_id, false)
    end

    Udo.Orders.broadcast_selfie_required(user_id)

    Udo.Push.notify_user(user_id, "pro", "Selfie needed", "Take a quick selfie to keep getting orders.", %{
      "type" => "selfie_request"
    })

    :ok
  end

  @doc """
  An order left the worker (delivered, cancelled, released, reassigned; Udo.Picking.mutate/4).
  With a pending request and no other active order, they go offline now and the app is told.
  """
  def after_order_left(user_id) do
    if state(user_id).requested_at != nil and not Udo.Orders.busy?(user_id) do
      :ok = Udo.Orders.set_online(user_id, false)
      Udo.Orders.broadcast_selfie_required(user_id)
    end

    :ok
  rescue
    # Never breaks the order change that called it.
    e -> Logger.error("[selfie] after_order_left failed user=#{user_id}: #{Exception.message(e)}")
  end

  ## Admin: the list on /a/selfie

  @doc "Providers (newest first), with their selfie state. `search` matches name, email or phone."
  def workers(search \\ "", limit \\ 100) do
    query =
      from p in AdminProfile,
        left_join: u in Udo.Accounts.User,
        on: u.id == p.id,
        where: p.is_provider == true or fragment("EXISTS (SELECT 1 FROM unnest(?) AS r WHERE lower(r) = 'provider')", p.roles),
        order_by: [desc: p.created_at],
        limit: ^limit,
        select: %{
          id: p.id,
          first_name: p.first_name,
          last_name: p.last_name,
          email: p.email,
          phone: u.phone,
          photo: coalesce(p.profile_image_url, p.profile_image),
          is_online: p.is_online
        }

    query = select_merge(query, ^state_select())

    query =
      case String.trim(search || "") do
        "" ->
          query

        q ->
          like = "%#{q}%"

          where(query, [p, u],
            ilike(p.first_name, ^like) or ilike(p.last_name, ^like) or ilike(p.email, ^like) or ilike(u.phone, ^like)
          )
      end

    query
    |> Repo.all()
    |> Enum.map(fn row -> Map.merge(row, to_state(row)) end)
  end

  @doc """
  Selfies older than the ones the profile keeps, from the worker's Cloudflare folder (newest
  first): `[%{"key", "at"}]`. File names start with the time, so that's when it was taken.
  """
  def older(user_id, profile_selfies) do
    kept = MapSet.new(profile_selfies, & &1["key"])
    oldest_ms = profile_selfies |> Enum.map(&taken_ms(&1["key"])) |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end)

    with b when is_binary(b) <- bucket() || {:error, :not_configured},
         {:ok, keys} <- UploadImage.list_private(b, "#{@folder}/#{user_id}/") do
      {:ok,
       keys
       |> Enum.reject(&MapSet.member?(kept, &1))
       |> Enum.map(&{&1, taken_ms(&1)})
       |> Enum.filter(fn {_key, ms} -> ms != nil and (oldest_ms == nil or ms < oldest_ms) end)
       |> Enum.sort_by(fn {_key, ms} -> ms end, :desc)
       |> Enum.map(fn {key, ms} -> %{"key" => key, "at" => ms |> DateTime.from_unix!(:millisecond) |> iso()} end)}
    end
  end

  @doc "A 10-minute link to one selfie (admins only: /a/selfie)."
  def signed_url(key) when is_binary(key), do: UploadImage.signed_key_url(key)
  def signed_url(_), do: nil

  ## Cleanup

  @doc """
  Once a day (Udo.Picking.Sweeper): deletes selfie files older than a year and drops them from
  profiles. Returns how many files were deleted.
  """
  def purge_old(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@retention_days * 86_400, :second)
    cutoff_ms = DateTime.to_unix(cutoff, :millisecond)

    with b when is_binary(b) <- bucket(),
         {:ok, keys} <- UploadImage.list_private(b, "#{@folder}/") do
      old = Enum.filter(keys, &((taken_ms(&1) || cutoff_ms) < cutoff_ms))
      Enum.each(old, &UploadImage.delete_private(b, &1))
      drop_old_entries(cutoff)
      length(old)
    else
      {:error, reason} ->
        Logger.error("[selfie] purge failed: #{inspect(reason)}")
        0

      nil ->
        0
    end
  end

  # One statement, only the "selfies" key: entries taken before `cutoff` are removed.
  defp drop_old_entries(cutoff) do
    Repo.query!(
      """
      UPDATE profiles SET verification_photos = jsonb_set(verification_photos, '{selfies}', (
        SELECT coalesce(jsonb_agg(e ORDER BY i), '[]'::jsonb)
        FROM jsonb_array_elements(verification_photos->'selfies') WITH ORDINALITY AS t(e, i)
        WHERE (e->>'at')::timestamptz >= $1))
      WHERE jsonb_typeof(verification_photos->'selfies') = 'array'
        AND EXISTS (SELECT 1 FROM jsonb_array_elements(verification_photos->'selfies') e WHERE (e->>'at')::timestamptz < $1)
      """,
      [cutoff]
    )

    :ok
  end

  @doc "Account deleted: every selfie file in the worker's folder goes, and the selfie keys on the profile (if it's still there)."
  def delete_all(user_id) do
    with b when is_binary(b) <- bucket(),
         {:ok, keys} <- UploadImage.list_private(b, "#{@folder}/#{user_id}/") do
      Enum.each(keys, &UploadImage.delete_private(b, &1))
    else
      {:error, reason} -> Logger.error("[selfie] delete_all failed user=#{user_id}: #{inspect(reason)}")
      nil -> :ok
    end

    from(p in AdminProfile,
      where: p.id == ^user_id,
      update: [set: [verification_photos: fragment("? - 'selfies' - 'selfie_requested_at' - 'selfie_requested_by'", p.verification_photos)]]
    )
    |> Repo.update_all([])

    :ok
  end

  ## Writing: lock the row, read the selfie keys, write only those keys back (never the ID photos).

  defp locked_update(user_id, fun) do
    Repo.transaction(fn ->
      row =
        from(p in AdminProfile, where: p.id == ^user_id, lock: "FOR UPDATE", select: ^state_select())
        |> Repo.one()

      if row == nil, do: Repo.rollback(:not_found)

      patch = fun.(to_state(row))

      if patch != %{} do
        from(p in AdminProfile,
          where: p.id == ^user_id,
          update: [set: [verification_photos: fragment("coalesce(?, '{}'::jsonb) || ?::jsonb", p.verification_photos, ^patch)]]
        )
        |> Repo.update_all([])
      end

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  ## Helpers

  # "Selfie/<id>/1760000000000-ab12cd34.jpg" -> 1760000000000
  defp taken_ms(key) when is_binary(key) do
    case Integer.parse(key |> Path.basename() |> String.split("-", parts: 2) |> hd()) do
      {ms, ""} -> ms
      _ -> nil
    end
  end

  defp taken_ms(_), do: nil

  defp parse_time(nil), do: nil

  defp parse_time(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp parse_time(_), do: nil

  defp iso(dt), do: dt |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
