defmodule Udo.Auth do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Auth.LoginToken

  alias Udo.Accounts.UserToken

  require Logger

  @login_token_ttl_seconds 60   # only needs to survive one redirect


  def send_otp(mode, identifier) when mode in ["phone", "email"] do
    send_otp(String.to_existing_atom(mode), identifier)
  end

  def send_otp(mode, identifier) when mode in [:phone, :email] do
    normalized_id = normalize(mode, identifier)

    result =
      case mode do
        :phone ->
          case hit_otp_limit(normalized_id) do
            :ok -> Udo.Auth.SupabaseClient.send_otp(normalized_id)
            :limited -> {:error, :rate_limited}
          end

        :email ->
          Udo.Auth.SupabaseClient.send_otp_email(normalized_id)
      end

    case result do
      {:ok, _} ->
        {:ok, :sent}

      {:error, reason} ->
        Logger.warning("send_otp failed (#{mode}): #{inspect(reason)}")
        {:error, reason}
    end
  end



  # Login texts per phone, so nobody can use a login box to spam a number: 1 a minute and
  # 5 an hour. In memory (ETS, created at boot), so a restart resets it. Never logs the phone.
  @otp_limits :otp_phone_limits
  @otp_per_minute 1
  @otp_per_hour 5

  @doc "Creates the in-memory login-text limits table. Called once from Udo.Application."
  def init_otp_limits do
    if :ets.whereis(@otp_limits) == :undefined,
      do: :ets.new(@otp_limits, [:named_table, :public, :set, write_concurrency: true])

    :ok
  end

  @doc false
  # Tests: forget all limits.
  def reset_otp_limits, do: :ets.delete_all_objects(@otp_limits)

  @doc false
  # Public for tests: counts one login text to `phone`, `:ok` or `:limited`.
  def hit_otp_limit(phone) do
    now = System.system_time(:second)
    minute = {phone, :minute, div(now, 60)}
    hour = {phone, :hour, div(now, 3600)}

    # Old windows go first, so the table stays small.
    :ets.select_delete(@otp_limits, [
      {{{:_, :minute, :"$1"}, :_}, [{:<, :"$1", div(now, 60)}], [true]},
      {{{:_, :hour, :"$1"}, :_}, [{:<, :"$1", div(now, 3600)}], [true]}
    ])

    if :ets.update_counter(@otp_limits, minute, 1, {minute, 0}) > @otp_per_minute or
         :ets.update_counter(@otp_limits, hour, 1, {hour, 0}) > @otp_per_hour do
      Logger.info("[auth] login text limited")
      :limited
    else
      :ok
    end
  end

  # def verify_otp(mode, identifier, code) when mode in [:phone, :email] do
  #   normalized_id = normalize(mode, identifier)

  #   case Udo.Auth.SupabaseClient.verify_otp(normalized_id, code) do
  #     {:ok, %{access_token: _token, user: _supabase_user}} ->
  #       # Call your existing 2-argument find_or_create_user
  #       local_user = find_or_create_user(mode, normalized_id)

  #       {:ok, issue_login_token(local_user)}

  #     {:error, reason} ->
  #       {:error, reason || :invalid_code}
  #   end
  # end

  def verify_otp(mode, identifier, code) when mode in [:phone, :email] do
    normalized_id = normalize(mode, identifier)

    result =
      case mode do
        :phone -> Udo.Auth.SupabaseClient.verify_otp(normalized_id, code)
        :email -> Udo.Auth.SupabaseClient.verify_otp_email(normalized_id, code)
      end

    case result do
      {:ok, %{access_token: _token, user: supabase_user}} ->
        local_user = find_or_create_user(mode, normalized_id, supabase_user.id)
        {:ok, issue_login_token(local_user)}

      {:error, reason} ->
        Logger.warning("verify_otp failed (#{mode}): #{inspect(reason)}")
        {:error, reason}
    end
  end


def exchange_login_token(token_string) do
  case Udo.Repo.get_by(LoginToken, token: token_string) do
    nil ->
      {:error, :invalid_token}

    %LoginToken{} = login_token ->
      # Delete the token so it can only be used once
      Udo.Repo.delete!(login_token)

      # Fetch the user using Udo.Repo
      # user = Udo.Repo.get!(Udo.Accounts.User, login_token.user_id)
      user =
        Udo.Accounts.User
        |> Udo.Repo.get!(login_token.user_id)
        |> Udo.Repo.preload(:profile)

      # Log the authenticated user straight to your terminal
      require Logger
      Logger.info("Successfully authenticated user: #{inspect(user)}")

      {:ok, user}
  end
end


  def generate_session_token(user) do
    Udo.Accounts.generate_user_session_token(user)
  end





  def get_user_by_session_token(token) do
  query =
      from t in UserToken,
        join: u in assoc(t, :user),
        where: t.token == ^token and t.expires_at > ^DateTime.utc_now(),
        select: u

    query
    |> Repo.one()
    |> Repo.preload(:profile)
  end


  def logout(user), do: user |> Ecto.Changeset.change(session_token: nil) |> Repo.update()

  # ---- Supabase Send SMS hook ----
  # Supabase makes the phone OTP, then POSTs it to /api/v1/auth/sms-hook for us
  # to deliver. Requests are signed per Standard Webhooks (webhook-id,
  # webhook-timestamp, webhook-signature) with SUPABASE_SMS_HOOK_SECRET ("v1,whsec_<base64>").

  @sms_hook_tolerance_s 300

  @doc "Verifies a Send SMS hook request and texts the code. `headers` is a map of lowercase names."
  def deliver_sms_otp(raw_body, headers) do
    secret = Application.get_env(:udo, :sms, [])[:hook_secret]

    with {:ok, payload} <- verify_sms_hook(raw_body, headers, secret),
         {:ok, phone, otp} <- extract_sms_hook(payload) do
      Udo.Auth.SnsClient.send_otp(phone, otp)
    end
  end

  @doc "Checks the hook signature over the raw body; returns the decoded payload."
  def verify_sms_hook(payload, headers, secret, now \\ System.os_time(:second))

  def verify_sms_hook(payload, %{} = headers, secret, now)
      when is_binary(payload) and is_binary(secret) and secret != "" do
    id = headers["webhook-id"]
    timestamp = headers["webhook-timestamp"]
    signatures = (headers["webhook-signature"] || "") |> String.split(" ", trim: true)

    with {:headers, true} <- {:headers, is_binary(id) and is_binary(timestamp) and signatures != []},
         {:headers, {t, ""}} <- {:headers, Integer.parse(timestamp)},
         {:fresh, true, _} <- {:fresh, abs(now - t) <= @sms_hook_tolerance_s, now - t},
         expected = sign_sms_hook(secret, "#{id}.#{timestamp}.#{payload}"),
         {:sig, true} <- {:sig, Enum.any?(signatures, &sms_hook_signature?(&1, expected))},
         {:json, {:ok, body}} <- {:json, Jason.decode(payload)} do
      {:ok, body}
    else
      {:headers, _} -> refuse_sms_hook("missing webhook headers (id/timestamp/signature)")
      {:fresh, false, skew} -> refuse_sms_hook("timestamp off by #{skew}s")
      {:sig, false} -> refuse_sms_hook("signature mismatch: configured secret #{fingerprint(secret)}")
      {:json, _} -> refuse_sms_hook("body is not valid JSON")
    end
  end

  def verify_sms_hook(_payload, _headers, secret, _now) when secret in [nil, ""],
    do: refuse_sms_hook("SUPABASE_SMS_HOOK_SECRET is not set")

  def verify_sms_hook(_payload, _headers, _secret, _now),
    do: refuse_sms_hook("missing webhook headers (id/timestamp/signature)")

  # Logs why (never the secret or signature) and gives the one error the controller knows.
  defp refuse_sms_hook(reason) do
    Logger.warning("[sms-hook] refused: #{reason}")
    {:error, :invalid_signature}
  end

  # Safe to log: compare with `printf %s '<secret>' | shasum -a 256 | cut -c1-8`.
  defp fingerprint(secret) do
    hash = :crypto.hash(:sha256, secret) |> Base.encode16(case: :lower) |> binary_part(0, 8)
    "sha256=#{hash} len=#{byte_size(secret)}"
  end

  # ---- internals ----


  # Phone and code out of the hook payload (same fallbacks as the old Go hook).
  defp extract_sms_hook(payload) do
    phone = present(get_in(payload, ["user", "phone"])) || present(payload["phone"])
    otp = present(get_in(payload, ["sms", "otp"])) || present(payload["otp"])

    cond do
      is_nil(phone) -> {:error, :missing_phone}
      is_nil(otp) -> {:error, :missing_otp}
      true -> {:ok, phone, otp}
    end
  end

  # Base64 HMAC-SHA256 with the hook secret (prefixes stripped, base64-decoded).
  defp sign_sms_hook(secret, content) do
    clean = secret |> String.replace_prefix("v1,", "") |> String.replace_prefix("whsec_", "")

    key =
      case Base.decode64(clean) do
        {:ok, key} -> key
        :error -> clean
      end

    :crypto.mac(:hmac, :sha256, key, content) |> Base.encode64()
  end

  defp sms_hook_signature?("v1," <> sig, expected), do: Plug.Crypto.secure_compare(sig, expected)
  defp sms_hook_signature?(_sig, _expected), do: false

  defp present(v) when is_binary(v) and v != "", do: v
  defp present(_), do: nil

  defp normalize(:email, email), do: String.downcase(String.trim(email))
  defp normalize(:phone, phone), do: Udo.Auth.SupabaseClient.format_phone(phone)

  defp issue_login_token(user) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    %LoginToken{}
    |> LoginToken.changeset(%{
      token: token,
      user_id: user.id,
      expires_at: DateTime.add(DateTime.utc_now(), @login_token_ttl_seconds, :second)
    })
    |> Repo.insert!()

    token
  end



# def find_or_create_user(:phone, identifier) do
#     normalized = Udo.Auth.SupabaseClient.format_phone(identifier)

#     case Udo.Repo.get_by(Udo.Accounts.User, phone: normalized) do
#       nil ->
#         %Udo.Accounts.User{}
#         |> Udo.Accounts.User.phone_changeset(%{phone: normalized})
#         |> Udo.Repo.insert!()

#       user ->
#         user
#     end
#   end

#   def find_or_create_user(:phone, identifier, auth_user_id) do
#     normalized = Udo.Auth.SupabaseClient.format_phone(identifier)

#     case Udo.Repo.get_by(Udo.Accounts.User, phone: normalized) do
#       nil ->
#         %Udo.Accounts.User{id: auth_user_id}
#         |> Udo.Accounts.User.phone_changeset(%{phone: normalized})
#         |> Udo.Repo.insert!()

#       user ->
#         user
#     end
#   end

# def find_or_create_user(:email, identifier) do
#     case Udo.Repo.get_by(Udo.Accounts.User, email: identifier) do
#       nil ->
#         %Udo.Accounts.User{}
#         |> Udo.Accounts.User.email_changeset(%{email: identifier})
#         |> Udo.Repo.insert!()

#       user ->
#         user
#     end
#   end


def find_or_create_user(mode, identifier, auth_user_id) do
  case Udo.Repo.get_by(Udo.Accounts.User, [{mode, identifier}]) do
      nil ->
        changeset_func = case mode do
          :phone -> &Udo.Accounts.User.phone_changeset/2
          :email -> &Udo.Accounts.User.email_changeset/2
        end

        %Udo.Accounts.User{id: auth_user_id}
        |> changeset_func.(%{mode => identifier})
        |> Udo.Repo.insert!()

      user ->
        user
    end
  end


end
