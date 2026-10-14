defmodule Udo.Mailer do
  @moduledoc """
  Sends email. `notify_admin/4` is the one way a visitor's message reaches us
  (/contact, /claimstore, and any later contact channel).

  In prod it goes out through Gmail SMTP (config/runtime.exs): from the "Sender Gmail" on
  /a/sitesettings, logged in with the GMAIL_APP_PASSWORD env var, to the "Notify email"
  (empty = the sender itself). Dev and tests use Swoosh's Local / Test adapter: no password.

  Spam limits live in memory (ETS table, created at boot), so a restart resets them and
  each server counts on its own:
    * same IP: 3 messages per 10 minutes
    * everyone: 100 messages per day (Gmail allows ~500, so a bot can't burn the account)

  Never logs the message, names, phone numbers, emails or the password.
  """
  use Swoosh.Mailer, otp_app: :udo
  require Logger

  alias Udo.SiteVariables

  @limits :contact_email_limits
  @ip_window_ms 10 * 60_000
  @ip_max 3
  @day_ms 24 * 60 * 60_000
  @day_cap 100
  @subject_max 200
  # One plain address: no spaces, commas, brackets or quotes (so no second address or header).
  @email_re ~r/^[^\s@,;<>"]+@[^\s@,;<>"]+\.[^\s@,;<>"]+$/

  @doc "Creates the in-memory limits table. Called once from Udo.Application."
  def init_limits do
    if :ets.whereis(@limits) == :undefined,
      do: :ets.new(@limits, [:named_table, :public, :set, write_concurrency: true])

    :ok
  end

  @doc false
  # Tests: forget all limits.
  def reset_limits, do: :ets.delete_all_objects(@limits)

  @doc """
  Emails `text` to the Notify email from /a/sitesettings. `reply_to` becomes Reply-To
  when it is one valid email. `ip` (visitor's IP, may be nil) is used for the spam limit.
  Returns `:ok`, `:error` (not set up, or the send failed) or `{:error, :limited}`.
  """
  def notify_admin(subject, text, reply_to, ip \\ nil) do
    with {:ok, from, to, opts} <- route(),
         :ok <- hit_limits(ip) do
      email =
        Swoosh.Email.new(to: to, from: from, subject: clean_subject(subject), text_body: text)

      email =
        case clean_reply_to(reply_to) do
          nil -> email
          address -> Swoosh.Email.reply_to(email, address)
        end

      send_email(email, opts)
    end
  end

  @doc "True when the Gmail App Password env var is set (never returns the password)."
  def password_set?, do: (config()[:password] || "") != ""

  defp smtp?, do: config()[:adapter] == Swoosh.Adapters.SMTP
  defp config, do: Application.get_env(:udo, __MODULE__, [])

  # Only the real SMTP sender needs the Gmail address and its password.
  defp route do
    sender = SiteVariables.sender_email()
    to = SiteVariables.notify_email() || sender

    cond do
      smtp?() and is_nil(sender) ->
        Logger.warning("Contact email not sent: no sender Gmail in site variables")
        :error

      smtp?() and not password_set?() ->
        Logger.warning("Contact email not sent: GMAIL_APP_PASSWORD is not set")
        :error

      is_nil(to) ->
        Logger.warning("Contact email not sent: no notify email in site variables")
        :error

      smtp?() ->
        {:ok, sender, to, [username: sender]}

      true ->
        {:ok, sender || "noreply@localhost", to, []}
    end
  end

  defp send_email(email, opts) do
    case deliver(email, opts) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        Logger.warning("Contact email not sent: mailer error (#{smtp_reason(reason)})")
        :error
    end
  rescue
    e ->
      Logger.warning("Contact email not sent: mailer raised #{inspect(e.__struct__)}")
      :error
  catch
    :exit, _ ->
      Logger.warning("Contact email not sent: mailer not running")
      :error
  end

  @doc false
  # Short, safe text for the log, like "permanent_failure auth_failed" or "permanent_failure code 535".
  # Only atoms and the 3-digit SMTP code: Gmail's reply text can hold an email address.
  def smtp_reason({_type, {failure, _host, reason}})
      when failure in [:permanent_failure, :temporary_failure],
      do: "#{failure} #{short_reason(reason)}"

  def smtp_reason(reason) when is_atom(reason), do: to_string(reason)
  def smtp_reason(_reason), do: "unknown"

  defp short_reason(reason) when is_atom(reason), do: to_string(reason)

  defp short_reason(<<code::binary-size(3), _::binary>>) do
    if code =~ ~r/^\d{3}$/, do: "code #{code}", else: "unknown"
  end

  defp short_reason(_reason), do: "unknown"

  @doc false
  # No line breaks: a "\r\n" in the subject could start a new header.
  def clean_subject(subject) do
    subject
    |> to_string()
    |> String.replace(~r/[\r\n]+/, " ")
    |> String.trim()
    |> String.slice(0, @subject_max)
  end

  @doc false
  # The visitor's email, or nil when it isn't exactly one valid address.
  def clean_reply_to(value) do
    address = value |> to_string() |> String.replace(~r/[\r\n]/, "") |> String.trim()
    if String.length(address) <= 254 and address =~ @email_re, do: address
  end

  defp hit_limits(ip) do
    now = System.system_time(:millisecond)
    cleanup(now)

    cond do
      over_ip_limit?(ip, now) ->
        {:error, :limited}

      over_day_cap?(now) ->
        if :ets.insert_new(@limits, {{:cap_warned, div(now, @day_ms)}, true}),
          do:
            Logger.warning(
              "Contact emails hit #{@day_cap} today; more are refused until tomorrow"
            )

        {:error, :limited}

      true ->
        :ok
    end
  end

  defp over_ip_limit?(nil, _now), do: false

  defp over_ip_limit?(ip, now) do
    key = {:ip, ip, div(now, @ip_window_ms)}
    :ets.update_counter(@limits, key, 1, {key, 0}) > @ip_max
  end

  defp over_day_cap?(now) do
    key = {:day, div(now, @day_ms)}
    :ets.update_counter(@limits, key, 1, {key, 0}) > @day_cap
  end

  # Old IP windows and days.
  defp cleanup(now) do
    ip_bucket = div(now, @ip_window_ms)
    day = div(now, @day_ms)

    :ets.select_delete(@limits, [
      {{{:ip, :_, :"$1"}, :_}, [{:<, :"$1", ip_bucket}], [true]},
      {{{:day, :"$1"}, :_}, [{:<, :"$1", day}], [true]},
      {{{:cap_warned, :"$1"}, :_}, [{:<, :"$1", day}], [true]}
    ])
  end
end
