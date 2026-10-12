defmodule Udo.Leads do
  @moduledoc """
  Leads: people who asked us to get in touch. One table for every source (see Udo.Lead).

  Talk to Jay (`request_call/1`, the floating widget, `POST /api/v1/talk-to-jay`):
  validate → limits → save the lead → answer right away → text the admin phone
  (Udo.SiteVariables) in the background, with one retry. `data.text` ends as
  "sent" or "failed", so /admin/leads can flag a missed text.

  Spam / cost limits live in memory (ETS table, created at boot), so a restart
  resets them and each server counts on its own:
    * same phone: one request per 10 minutes (a repeat is answered OK, nothing saved)
    * same IP: 3 requests per 10 minutes
    * everyone: 30 requests per hour; the first time it's hit, one alert text to the admin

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
    "#{Udo.company_name()}: Call lead NOW: #{lead.name}, #{format_phone(lead.phone)}. From #{lead.data["page"]}. " <>
      "Leads: #{leads_url()}"
  end

  defp leads_url, do: UdoWeb.Endpoint.url() <> "/admin/leads"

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

  # 10 US digits (a leading 1 is dropped), else nil.
  defp phone_digits(phone) do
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

  @doc "Counts one request from `ip`. `:ok` or `:limited` (more than 3 in this 10-minute window)."
  def hit_ip(nil), do: :ok

  def hit_ip(ip) do
    bucket = div(now_ms(), @ip_window_ms)
    count = :ets.update_counter(@limits, {:ip, ip, bucket}, 1, {{:ip, ip, bucket}, 0})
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

  # ── Admin (/admin/leads) ──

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
