defmodule Udo.Auth do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Auth.LoginToken

  alias Udo.Accounts.UserToken

  require Logger

  @login_token_ttl_seconds 60   # only needs to survive one redirect

  # SMS costs money per text: caps per hour (see "SMS limits" below).
  @otp_per_identifier 5
  # Wrong codes per phone/email per hour, then that phone/email is locked for the hour.
  @wrong_codes_per_identifier 5
  @otp_per_ip 10


  def send_otp(mode, identifier) when mode in ["phone", "email"] do
    send_otp(String.to_existing_atom(mode), identifier)
  end

  def send_otp(mode, identifier) when mode in [:phone, :email] do
    normalized_id = normalize(mode, identifier)

    result =
      with :ok <- check_us_phone(mode, normalized_id),
           :ok <- rate_limit_otp(normalized_id) do
        case mode do
          :phone -> Udo.Auth.SupabaseClient.send_otp(normalized_id)
          :email -> Udo.Auth.SupabaseClient.send_otp_email(normalized_id)
        end
      end

    case result do
      {:error, reason} when reason in [:rate_limited, :unsupported_phone] ->
        {:error, reason}

      {:ok, _} ->
        {:ok, :sent}

      {:error, reason} ->
        Logger.warning("send_otp failed (#{mode}): #{inspect(reason)}")
        {:error, reason}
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

    with :ok <- check_guesses(normalized_id) do
      result =
        case mode do
          :phone -> Udo.Auth.SupabaseClient.verify_otp(normalized_id, code)
          :email -> Udo.Auth.SupabaseClient.verify_otp_email(normalized_id, code)
        end

      case result do
        {:ok, %{user: supabase_user} = result} ->
          local_user = find_or_create_user(mode, normalized_id, supabase_user.id)
          # A merge left Google/Apple to connect: this fresh session lets them do it now.
          if link_pending(local_user.id), do: keep_supabase_session(local_user.id, result[:refresh_token])
          {:ok, issue_login_token(local_user)}

        {:error, reason} ->
          wrong_guess(normalized_id)
          Logger.warning("verify_otp failed (#{mode}): #{inspect(reason)}")
          {:error, reason}
      end
    end
  end


def exchange_login_token(token_string) when is_binary(token_string) do
  case Udo.Repo.get_by(LoginToken, token: token_string) do
    nil ->
      {:error, :invalid_token}

    %LoginToken{} = login_token ->
      # Delete the token so it can only be used once (also when it has expired)
      Udo.Repo.delete!(login_token)

      if DateTime.compare(login_token.expires_at, DateTime.utc_now()) == :gt do
        user =
          Udo.Accounts.User
          |> Udo.Repo.get!(login_token.user_id)
          |> Udo.Repo.preload(:profile)

        Logger.info("login token exchanged for user #{user.id}")
        {:ok, user}
      else
        {:error, :expired_token}
      end
  end
end

def exchange_login_token(_), do: {:error, :invalid_token}


  def generate_session_token(user) do
    Udo.Accounts.generate_user_session_token(user)
  end





  defdelegate get_user_by_session_token(token), to: Udo.Accounts

  @doc "Ends one session: deletes its token row, so the token stops working everywhere."
  def logout(token) when is_binary(token) do
    Repo.delete_all(from t in UserToken, where: t.token == ^token)
    :ok
  end

  def logout(_), do: :ok

  # ---- Supabase Send SMS hook ----
  # Supabase makes the phone OTP, then POSTs it to /api/v1/auth/sms-hook for us
  # to deliver. Requests are signed per Standard Webhooks (webhook-id,
  # webhook-timestamp, webhook-signature) with SUPABASE_SMS_HOOK_SECRET ("v1,whsec_<base64>").

  @sms_hook_tolerance_s 300

  @doc "Verifies a Send SMS hook request and texts the code. `headers` is a map of lowercase names."
  def deliver_sms_otp(raw_body, headers) do
    secret = Application.get_env(:udo, :sms, [])[:hook_secret]

    with {:ok, payload} <- verify_sms_hook(raw_body, headers, secret),
         {:ok, phone, otp} <- extract_sms_hook(payload),
         # Every text we pay for passes here, whichever endpoint asked Supabase for it.
         :ok <- rate_limit(:sms, phone, @otp_per_identifier) do
      Udo.Auth.SnsClient.send_otp(phone, otp)
    end
  end

  # ---- SMS limits ----
  # Fixed windows (one hour unless said otherwise) counted in an ETS table (in memory, this
  # server only; resets on deploy; the Supabase dashboard SMS limit is the backstop). Keys hold
  # an HMAC of the phone/email/IP, never the raw value, and the window's start in seconds.

  @rate_table :otp_rate_limit
  @rate_window_s 3600

  @doc "Creates the limits table. Called once from Udo.Application.start/2."
  def init_rate_limits do
    :ets.new(@rate_table, [:named_table, :public, :set, write_concurrency: true])
    :ok
  end

  @doc "Counts one hit for `value` under `kind`; `{:error, :rate_limited}` past `max` in this window."
  def rate_limit(kind, value, max, window_s \\ @rate_window_s) when is_binary(value) do
    key = rate_window_key(kind, value, window_s)

    if :ets.update_counter(@rate_table, key, 1, {key, 0}) <= max,
      do: :ok,
      else: {:error, :rate_limited}
  end

  # Codes to one phone/email: 1 a minute, then 5 an hour. The minute check goes first, so a
  # blocked "resend" doesn't use up one of the hour's texts.
  defp rate_limit_otp(identifier) do
    with :ok <- rate_limit(:otp_minute, identifier, Application.get_env(:udo, :otp_per_minute, 1), 60),
         do: rate_limit(:otp, identifier, @otp_per_identifier)
  end

  defp rate_window_key(kind, value, window_s) do
    now = System.os_time(:second)
    {kind, rate_key(value), now - rem(now, window_s)}
  end

  # Wrong-code limit: checked before asking Supabase (so a locked phone can't keep guessing,
  # even with the right code), counted after Supabase says no.
  defp check_guesses(identifier) do
    if rate_count(:wrong_code, identifier) < @wrong_codes_per_identifier,
      do: :ok,
      else: {:error, :too_many_attempts}
  end

  defp wrong_guess(identifier) do
    rate_limit(:wrong_code, identifier, @wrong_codes_per_identifier)
    :ok
  end

  defp rate_count(kind, value) do
    key = rate_window_key(kind, value, @rate_window_s)

    case :ets.lookup(@rate_table, key) do
      [{^key, count}] -> count
      [] -> 0
    end
  end

  @doc "Per-IP cap for the public send-otp endpoint."
  def rate_limit_ip(ip) when is_binary(ip), do: rate_limit(:ip, ip, @otp_per_ip)

  @doc "Drops counts from past windows (all are an hour or shorter). Run every 10 minutes (Udo.Application)."
  def sweep_rate_limits do
    cutoff = System.os_time(:second) - @rate_window_s
    :ets.select_delete(@rate_table, [{{{:_, :_, :"$1"}, :_}, [{:"=<", :"$1", cutoff}], [true]}])
  end

  @doc false
  def reset_rate_limits, do: :ets.delete_all_objects(@rate_table)

  defp rate_key(value) do
    secret = Application.get_env(:udo, :otp_hash_secret) || UdoWeb.Endpoint.config(:secret_key_base)
    :crypto.mac(:hmac, :sha256, secret, value)
  end

  # US numbers only for now: +1 and 10 digits.
  defp check_us_phone(:phone, phone),
    do: if(Regex.match?(~r/^\+1\d{10}$/, phone), do: :ok, else: {:error, :unsupported_phone})

  defp check_us_phone(:email, _), do: :ok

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

  @doc "One-time token the web posts to /session to sign in as `user` (e.g. after a checkout merge)."
  def web_login_token(user), do: issue_login_token(user)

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



  # ==== Google + Apple sign-in ====
  # Supabase stays inside this file and Udo.Auth.SupabaseClient. Everything else only
  # sees our users.id (which equals Supabase's user id) and our own session tokens.

  alias Udo.Auth.SupabaseClient
  alias Udo.Accounts.{Profile, User}

  @providers ~w(google apple)
  @phone_codes_per_user 5
  # How long a phone-verified Supabase session may be used for settings (add/remove a login).
  @reauth_max_age_s 15 * 60
  # How long "Connect Google" stays offered after a checkout merge.
  @link_pending_days 7
  @ticket_max_age_s 300
  # Orders in these states block deleting the account (pending = never paid).
  @active_order_statuses ~w(placed confirmed accepted picking picked in_transit)

  def providers, do: @providers

  # The Google/Apple on/off switch: one row in the metadata table, flipped on /admin.
  # No row yet = on.
  @social_setting_id "setting_social_login"

  @doc "The Google/Apple buttons show (web and apps) only while this is on."
  def social_enabled? do
    case Repo.get(Udo.Metadata, @social_setting_id) do
      %Udo.Metadata{data: %{"enabled" => false}} -> false
      _ -> true
    end
  end

  @doc "Turns the Google/Apple buttons on or off everywhere (the /admin switch)."
  def set_social_enabled(on) when is_boolean(on) do
    %Udo.Metadata{}
    |> Udo.Metadata.changeset(%{id: @social_setting_id, type: "setting", data: %{"enabled" => on}})
    |> Repo.insert(on_conflict: {:replace, [:data, :updated_at]}, conflict_target: :id)
  end

  @doc "Deep-link scheme for an app client (\"ic\", \"ip\", \"ac\", \"ap\"); nil for web or unknown."
  def app_scheme(client), do: Application.get_env(:udo, :social_auth, [])[:app_schemes][client]

  @doc "Our user for a Supabase session from Google/Apple; made on first login."
  def oauth_login(session, name \\ %{})

  def oauth_login(%{user: %{id: id} = sb}, name) when is_binary(id) do
    user = Repo.get(User, id) || create_oauth_user(sb)
    # Apple sends the name only on the very first login, so save it right away.
    save_name(user.id, present(name["first_name"]) || sb.first_name, present(name["last_name"]) || sb.last_name)
    {:ok, Repo.preload(user, :profile, force: true)}
  end

  def oauth_login(_, _), do: {:error, :no_user}

  @doc "Native Sign in with Apple (iOS): Supabase checks the token, then same as oauth_login/2."
  def id_token_login(provider, id_token, nonce, name \\ %{}) when provider in @providers do
    with {:ok, session} <- SupabaseClient.sign_in_id_token(provider, id_token, nonce),
         do: oauth_login(session, name)
  end

  @doc "Where the browser starts a Google/Apple login."
  def authorize_url(provider, redirect_to, code_challenge) when provider in @providers,
    do: {:ok, SupabaseClient.authorize_url(provider, redirect_to, code_challenge)}

  @doc "The browser came back with `code`: the Supabase session (user + provider tokens)."
  def exchange_code(code, verifier), do: SupabaseClient.exchange_pkce(code, verifier)

  defp create_oauth_user(%{id: id, email: email}) do
    # The email is a convenience only (it may be an Apple relay address). Skip it if
    # another account already has it; the user id is what counts.
    email = if email && !Repo.exists?(from u in User, where: u.email == ^email), do: email

    %User{id: id, email: email}
    |> Repo.insert(on_conflict: :nothing, conflict_target: :id)

    Repo.get!(User, id)
  end

  @doc "Web sign-up form: save the typed name for the user behind a fresh login token (only if none yet)."
  def save_signup_name(login_token, full_name) when is_binary(full_name) do
    case Repo.get_by(LoginToken, token: login_token) do
      %LoginToken{user_id: user_id} ->
        [first | rest] = String.split(String.trim(full_name), " ", parts: 2)
        save_name(user_id, present(first), List.first(rest))

      nil ->
        :ok
    end
  end

  defp save_name(_user_id, nil, _last), do: :ok

  defp save_name(user_id, first, last) do
    case Repo.get(Profile, user_id) do
      %Profile{first_name: name} when is_binary(name) and name != "" -> :ok
      _ -> Udo.Accounts.upsert_profile(user_id, %{"first_name" => first, "last_name" => last || ""})
    end
  end

  # ---- PKCE ----
  # Same idea used twice: our server ↔ Supabase, and each app ↔ our server (so a
  # stolen deep link is useless without the app's secret verifier).

  def new_pkce_verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  def pkce_challenge(verifier), do: :crypto.hash(:sha256, verifier) |> Base.url_encode64(padding: false)

  @doc "One-time login for an app after the browser flow: bound to the app's PKCE challenge, 60 s."
  def app_login_token(%User{id: id}, app_challenge),
    do: Phoenix.Token.sign(UdoWeb.Endpoint, "app_login", %{"u" => id, "c" => app_challenge})

  def exchange_app_login(token, verifier) when is_binary(token) and is_binary(verifier) do
    with {:ok, %{"u" => id, "c" => challenge}} <-
           Phoenix.Token.verify(UdoWeb.Endpoint, "app_login", token, max_age: @login_token_ttl_seconds),
         true <- Plug.Crypto.secure_compare(pkce_challenge(verifier), challenge) || {:error, :bad_verifier},
         %User{} = user <- Repo.get(User, id) || {:error, :invalid_token} do
      {:ok, user}
    else
      {:error, :bad_verifier} -> {:error, :bad_verifier}
      _ -> {:error, :invalid_token}
    end
  end

  def exchange_app_login(_, _), do: {:error, :invalid_token}

  @doc "Short-lived ticket so a browser can start a link/delete flow for a signed-in user."
  def oauth_ticket(%User{id: id}, mode) when mode in ["link", "delete"],
    do: Phoenix.Token.sign(UdoWeb.Endpoint, "oauth_ticket", %{"u" => id, "m" => mode})

  def verify_oauth_ticket(ticket, mode) when is_binary(ticket) do
    case Phoenix.Token.verify(UdoWeb.Endpoint, "oauth_ticket", ticket, max_age: @ticket_max_age_s) do
      {:ok, %{"u" => id, "m" => ^mode}} -> {:ok, id}
      _ -> {:error, :invalid_ticket}
    end
  end

  def verify_oauth_ticket(_, _), do: {:error, :invalid_ticket}

  # ---- Phone step (checkout, shopper onboarding, settings) ----

  @doc "Texts a code to `phone` for a signed-in user. Same limits as login, plus 5/user/hour."
  def send_phone_code(%User{} = user, phone) when is_binary(phone) do
    phone = normalize(:phone, phone)

    with :ok <- check_us_phone(:phone, phone),
         :ok <- rate_limit(:otp_minute, phone, Application.get_env(:udo, :otp_per_minute, 1), 60),
         :ok <- rate_limit(:user, user.id, @phone_codes_per_user),
         :ok <- rate_limit(:otp, phone, @otp_per_identifier),
         {:ok, _} <- Udo.Auth.SupabaseClient.send_otp(phone) do
      {:ok, phone}
    end
  end

  @doc """
  Checks the code, then:
    * phone was free → saved on this user: `{:ok, :saved, user}`
    * phone is already this user's → `{:ok, :saved, user}` (also counts as a fresh re-check)
    * phone is another account's → `{:ok, :belongs_to_other, merge_token}` at checkout
      (`purpose: :checkout`), `{:error, :phone_taken}` anywhere else.
  Only our users table decides who owns a phone. The code is the proof: nothing is
  saved or linked before it checks out.
  """
  def verify_phone_code(%User{} = user, phone, code, purpose \\ :checkout) do
    phone = normalize(:phone, phone)

    with :ok <- check_us_phone(:phone, phone),
         :ok <- check_guesses(phone),
         {:ok, %{user: sb, refresh_token: refresh}} <- verify_phone_with_supabase(phone, code) do
      # Safety: if Supabase's user for this phone is a real account of ours, it's the owner.
      owner = Repo.get_by(User, phone: phone) || Repo.get(User, sb.id)

      cond do
        owner && owner.id == user.id ->
          keep_supabase_session(user.id, refresh)
          {:ok, :saved, Repo.get!(User, user.id)}

        owner && purpose == :checkout ->
          keep_supabase_session(owner.id, refresh)
          {:ok, :belongs_to_other, merge_token(user, owner)}

        owner ->
          {:error, :phone_taken}

        true ->
          save_free_phone(user, phone, sb.id)
      end
    end
  end

  defp verify_phone_with_supabase(phone, code) do
    case Udo.Auth.SupabaseClient.verify_otp(phone, code) do
      {:ok, _} = ok ->
        ok

      error ->
        wrong_guess(phone)
        error
    end
  end

  # The phone isn't on any of our accounts. Supabase's user for it is a leftover (just
  # made by this code, or from an abandoned step): remove it, then put the phone on ours.
  defp save_free_phone(user, phone, supabase_id) do
    with :ok <- if(supabase_id == user.id, do: :ok, else: SupabaseClient.admin_delete_user(supabase_id)),
         :ok <- SupabaseClient.admin_update_user(user.id, %{phone: phone, phone_confirm: true}),
         {:ok, user} <- user |> User.phone_changeset(%{phone: phone}) |> Repo.update() do
      {:ok, :saved, user}
    else
      {:error, reason} = error ->
        Logger.error("phone step: saving the phone failed for user #{user.id}: #{inspect(reason)}")
        error
    end
  end

  defp merge_token(%User{id: from}, %User{id: into}),
    do: Phoenix.Token.sign(UdoWeb.Endpoint, "merge", %{"from" => from, "into" => into})

  @doc """
  "We'll use your other account": the signed-in (new) user B moves into account A,
  whose phone they just proved. Always lands the user in A:
    * B empty → B's carts and devices move to A, B is deleted, Google/Apple is offered
      for linking after the order: `{:ok, :merged, a, session_token}`
    * B has data → nothing deleted, logged for support: `{:ok, :kept_both, a, session_token}`
  `session_token` is a new session for A (nil with `new_session: false`, used by the web).
  """
  def merge_accounts(user, token, opts \\ [])

  def merge_accounts(%User{id: b_id} = b, token, opts) when is_binary(token) do
    with {:ok, %{"from" => ^b_id, "into" => a_id}} <-
           Phoenix.Token.verify(UdoWeb.Endpoint, "merge", token, max_age: @reauth_max_age_s),
         %User{} = a <- Repo.get(User, a_id) do
      session = if Keyword.get(opts, :new_session, true), do: Udo.Accounts.generate_user_session_token(a)

      # Checked here, outside move_and_delete's transaction, on purpose (see account_empty?/1).
      status =
        if account_empty?(b) do
          move_and_delete(b, a, session)
        else
          Logger.warning("account_merge_skipped a=#{a.id} b=#{b.id}")
          :kept_both
        end

      {:ok, status, Repo.preload(a, :profile, force: true), session}
    else
      _ -> {:error, :invalid_token}
    end
  end

  def merge_accounts(_, _, _), do: {:error, :invalid_token}

  # Never call account_empty?/1 (or anything that may fail a query) inside this
  # transaction: one failed query would make the rest of it fail too.
  defp move_and_delete(b, a, session) do
    provider = social_provider(b.id)

    result =
      safe_transaction(fn ->
        move_carts(b.id, a.id)
        move_devices(b.id, a.id, session)
        delete_user_rows!(b.id)
      end)

    with {:ok, _} <- result,
         # Ours first, then Supabase's: our tables never rely on Supabase's cascade.
         :ok <- SupabaseClient.admin_delete_user(b.id) do
      if provider, do: mark_link_pending(a.id, provider)
      :merged
    else
      error ->
        # They're in A either way (the code proved it). Phone login keeps working.
        Logger.error("account_merge_failed a=#{a.id} b=#{b.id}: #{inspect(error)}")
        :merged
    end
  end

  defp social_provider(user_id) do
    case SupabaseClient.admin_get_user(user_id) do
      {:ok, %{identities: ids}} -> Enum.find_value(ids, &(&1.provider in @providers && &1.provider))
      _ -> nil
    end
  end

  defp move_carts(from_id, to_id) do
    from(c in Udo.Carts.Cart, where: c.user_id == ^from_id, preload: :items)
    |> Repo.all()
    |> Enum.each(fn cart ->
      brand = %{id: cart.brand_id, name: cart.brand_name, logo_url: cart.brand_logo_url}
      Udo.Carts.merge_lines(to_id, brand, Enum.map(cart.items, &{&1, &1.quantity}))
    end)
  end

  # Devices hang off a session; put them on A's new session so pushes keep arriving.
  defp move_devices(_from_id, _to_id, nil), do: :ok

  defp move_devices(from_id, to_id, session) do
    %UserToken{id: token_id} = Repo.get_by!(UserToken, token: session)

    from(d in Udo.Devices.DeviceToken, where: d.user_id == ^from_id)
    |> Repo.update_all(set: [user_id: to_id, user_token_id: token_id])
  end

  # Other rows that tie someone to an account. Many belong to the old Go backend (BK),
  # which is still live, so we look at them too. Carts and devices aren't here: a merge
  # moves them. Tokens and search history are throwaway.
  @owned_rows [
    {"messages", "sender_id"},
    {"messages", "recipient_id"},
    {"messages", "reported_by_id"},
    {"order_tracking_geologs", "worker_id"},
    {"zone_interests", "user_id"},
    {"habits", "user_id"},
    {"spanish_words", "user_id"},
    {"favorites", "user_id"},
    {"brand_location_reviews", "user_id"},
    {"notifications", "user_id"},
    {"payments", "user_id"},
    {"transactions", "user_id"},
    {"service_profiles", "id"},
    {"service_profiles", "user_id"},
    {"login_tokens", "user_id"},
    {"pro_availabilities", "user_id"},
    {"reviews", "provider_id"},
    {"reviews", "reviewer_id"},
    {"trips", "customer_id"}
  ]

  @doc """
  True only when we're sure the account holds nothing worth keeping: no orders (as
  customer or shopper), addresses, saved card, shopper status, or any row in
  `@owned_rows`. Any doubt (a failed query) means "not empty", so nothing is deleted.

  Must run BEFORE the merge transaction, never inside it: in Postgres one failed
  query inside a transaction makes every later query in it fail too.
  """
  def account_empty?(%User{id: id}) do
    profile = Repo.get(Udo.Admin.AdminProfile, id)
    customer = Repo.get(Profile, id)

    not Repo.exists?(from o in Udo.Orders.Order, where: o.user_id == ^id or o.shopper_id == ^id) and
      not Repo.exists?(from a in Udo.Address, where: a.user_id == ^id) and
      is_nil(customer && customer.stripe_customer_id) and
      is_nil(customer && customer.saved_payment_method) and
      not shopper?(profile) and
      not Enum.any?(@owned_rows, fn {table, column} -> has_rows?(table, column, id) end)
  rescue
    e ->
      Logger.warning("account_empty? check failed, treating as not empty: #{Exception.message(e)}")
      false
  end

  # A table that doesn't exist (e.g. BK's tables in the test DB) has no rows: a sure
  # answer, not a guess. Any other error raises and the caller says "not empty".
  # `::text` covers both uuid and the old text id columns.
  defp has_rows?(table, column, id) do
    case Repo.query!("select to_regclass($1)::text", ["public." <> table]).rows do
      [[nil]] ->
        false

      _ ->
        %{rows: [[found]]} =
          Repo.query!(~s|select exists(select 1 from "#{table}" where "#{column}"::text = $1)|, [id])

        found
    end
  end

  defp shopper?(nil), do: false

  defp shopper?(profile) do
    profile.is_provider == true or
      Enum.any?(profile.roles || [], &(String.downcase(&1) == "provider")) or
      not is_nil(profile.stripe_connected_acct_id)
  end

  # A transaction that turns a database refusal (e.g. a foreign key) into {:error, _}
  # instead of crashing, so callers can stop cleanly.
  defp safe_transaction(fun) do
    Repo.transaction(fun)
  rescue
    e in [Postgrex.Error, Ecto.ConstraintError] -> {:error, Exception.message(e)}
  end

  # Our rows only. Carts, addresses, tokens, devices… go with the user row (their FKs
  # cascade); orders and messages stay and stop pointing at the user.
  defp delete_user_rows!(user_id) do
    Repo.delete_all(from p in Profile, where: p.id == ^user_id)
    Repo.delete_all(from u in User, where: u.id == ^user_id)
  end

  # ---- Kept Supabase session (encrypted, never sent to an app, used once then replaced) ----

  defp keep_supabase_session(_user_id, nil), do: :ok

  defp keep_supabase_session(user_id, refresh_token) do
    Repo.delete_all(from t in UserToken, where: t.user_id == ^user_id and t.context == "supabase_session")

    Repo.insert!(%UserToken{
      user_id: user_id,
      context: "supabase_session",
      token: Plug.Crypto.encrypt(secret(), "supabase_session", refresh_token),
      expires_at: DateTime.utc_now() |> DateTime.add(@link_pending_days, :day) |> DateTime.truncate(:second)
    })

    :ok
  end

  # A Supabase access token for the user, if they proved their phone within `max_age_s`.
  defp supabase_access_token(user_id, max_age_s) do
    since = DateTime.add(DateTime.utc_now(), -max_age_s, :second)

    with %UserToken{} = row <-
           Repo.one(
             from t in UserToken,
               where: t.user_id == ^user_id and t.context == "supabase_session" and t.inserted_at > ^since
           ) || {:error, :needs_phone_check},
         {:ok, refresh} <- Plug.Crypto.decrypt(secret(), "supabase_session", row.token, max_age: max_age_s),
         {:ok, %{access_token: access, refresh_token: next}} <- SupabaseClient.refresh_session(refresh) do
      # Refresh tokens work once: keep the new one (same age, so the window doesn't grow).
      row
      |> Ecto.Changeset.change(token: Plug.Crypto.encrypt(secret(), "supabase_session", next))
      |> Repo.update!()

      {:ok, access}
    else
      {:error, :needs_phone_check} -> {:error, :needs_phone_check}
      _ -> {:error, :needs_phone_check}
    end
  end

  defp secret, do: UdoWeb.Endpoint.config(:secret_key_base)

  # ---- "Connect Google so it opens this account next time" ----

  defp mark_link_pending(user_id, provider) do
    clear_link_pending(user_id)

    Repo.insert!(%UserToken{
      user_id: user_id,
      context: "link_pending",
      token: "#{provider}:#{user_id}",
      expires_at: DateTime.utc_now() |> DateTime.add(@link_pending_days, :day) |> DateTime.truncate(:second)
    })
  end

  @doc "\"google\" / \"apple\" when a merge left a login to connect, else nil."
  def link_pending(user_id) do
    now = DateTime.utc_now()

    Repo.one(
      from t in UserToken,
        where: t.user_id == ^user_id and t.context == "link_pending" and t.expires_at > ^now,
        select: t.token,
        limit: 1
    )
    |> case do
      nil -> nil
      token -> token |> String.split(":") |> hd()
    end
  end

  def clear_link_pending(user_id),
    do: Repo.delete_all(from t in UserToken, where: t.user_id == ^user_id and t.context == "link_pending")

  @doc """
  Where the browser goes to connect Google/Apple to this account. Allowed right after a
  merge (the offer lasts 7 days) or within 15 minutes of a phone re-check in settings.
  """
  def link_url(%User{id: id}, provider, redirect_to, code_challenge) when provider in @providers do
    max_age = if link_pending(id) == provider, do: @link_pending_days * 86_400, else: @reauth_max_age_s

    with {:ok, access} <- supabase_access_token(id, max_age),
         do: SupabaseClient.link_identity_url(access, provider, redirect_to, code_challenge)
  end

  @doc "Phone / Google / Apple, each connected or not."
  def list_logins(%User{} = user) do
    with {:ok, sb} <- SupabaseClient.admin_get_user(user.id) do
      providers = Enum.map(sb.identities, & &1.provider)

      {:ok,
       %{
         phone: is_binary(user.phone),
         google: "google" in providers,
         apple: "apple" in providers,
         link_pending: link_pending(user.id)
       }}
    end
  end

  @doc "Removes Google/Apple. Never the last login (they'd be locked out). Needs a fresh phone check."
  def unlink_login(%User{} = user, provider) when provider in @providers do
    with {:ok, sb} <- SupabaseClient.admin_get_user(user.id),
         %{id: identity_id} <- Enum.find(sb.identities, &(&1.provider == provider)) || {:error, :not_connected},
         others = Enum.count(sb.identities, &(&1.provider in @providers and &1.provider != provider)),
         true <- (is_binary(user.phone) or others > 0) || {:error, :last_login},
         {:ok, access} <- supabase_access_token(user.id, @reauth_max_age_s) do
      SupabaseClient.unlink_identity(access, identity_id)
    end
  end

  # ---- Delete account (Apple requires it in-app) ----

  @doc """
  Deletes the account. Blocked while an order (or shopper job) is in progress.
  Apple users: pass `apple_authorization_code:` + `apple_client_id:` (iOS) or
  `apple_refresh_token:` (web/Android browser flow) to revoke our Apple access.

  Our rows go first, in a transaction. If the database refuses, nothing else is
  touched and it returns `{:error, :delete_failed}`. After that, Stripe, Apple and
  Supabase clean-ups never undo the delete; a failure logs `[delete_cleanup]` at
  error level so it can be cleaned up by hand.
  """
  def delete_account(%User{id: id} = user, opts \\ []) do
    if Repo.exists?(
         from o in Udo.Orders.Order,
           where: (o.user_id == ^id or o.shopper_id == ^id) and o.status in @active_order_statuses
       ) do
      {:error, :active_order}
    else
      # Read what's needed before anything is deleted.
      stripe_customer = (profile = Repo.get(Profile, id)) && profile.stripe_customer_id
      provider = social_provider(id)
      # Tests inject a failing delete here; the real path always uses delete_user_rows!/1.
      delete_rows = Keyword.get(opts, :delete_rows, &delete_user_rows!/1)

      case safe_transaction(fn -> delete_rows.(id) end) do
        {:ok, _} ->
          delete_stripe_customer(id, stripe_customer)
          # Their selfie files in R2 go with the account (logs its own errors, never raises).
          Udo.Orders.Selfie.delete_all(id)
          revoke_apple(user, provider, opts)

          case SupabaseClient.admin_delete_user(id) do
            :ok -> :ok
            error -> cleanup_failed("supabase", id, error)
          end

          Logger.info("account deleted: user #{id}")
          :ok

        {:error, reason} ->
          Logger.error("delete_account: our rows for user #{id} weren't deleted: #{inspect(reason)}")
          {:error, :delete_failed}
      end
    end
  end

  # One searchable line per clean-up that didn't happen after our rows were deleted.
  defp cleanup_failed(step, user_id, error),
    do: Logger.error("[delete_cleanup] #{step} failed user=#{user_id}: #{inspect(error)}")

  defp delete_stripe_customer(_user_id, nil), do: :ok

  defp delete_stripe_customer(user_id, customer_id) do
    case Udo.Payments.adapter().delete_customer(customer_id) do
      :ok -> :ok
      error -> cleanup_failed("stripe", user_id, error)
    end
  end

  # `provider` was read before the rows were deleted. Apple tokens are never stored:
  # the code / refresh token comes from the client in this same request.
  defp revoke_apple(user, provider, opts) do
    apple = Application.get_env(:udo, :apple, [])

    result =
      cond do
        code = opts[:apple_authorization_code] ->
          client_id = opts[:apple_client_id]

          if client_id in (apple[:bundle_ids] || []) do
            with {:ok, refresh} <- apple_refresh_token(code, client_id), do: apple_revoke(refresh, client_id)
          else
            {:error, :unknown_client_id}
          end

        refresh = opts[:apple_refresh_token] ->
          apple_revoke(refresh, apple[:services_id])

        true ->
          :skipped
      end

    case result do
      :ok -> Logger.info("apple_revoked user=#{user.id}")
      :skipped -> if provider == "apple", do: cleanup_failed("apple", user.id, :no_apple_code)
      error -> cleanup_failed("apple", user.id, error)
    end
  end

  defp apple_refresh_token(code, client_id) do
    form = [client_id: client_id, client_secret: apple_client_secret(client_id), code: code, grant_type: "authorization_code"]

    case apple_post("/auth/token", form) do
      {:ok, %{"refresh_token" => refresh}} -> {:ok, refresh}
      {:ok, _} -> {:error, :no_refresh_token}
      error -> error
    end
  end

  defp apple_revoke(token, client_id) do
    form = [client_id: client_id, client_secret: apple_client_secret(client_id), token: token, token_type_hint: "refresh_token"]
    with {:ok, _} <- apple_post("/auth/revoke", form), do: :ok
  end

  defp apple_post(path, form) do
    [method: :post, url: "https://appleid.apple.com" <> path, form: form, receive_timeout: 15_000]
    |> Keyword.merge(Application.get_env(:udo, :apple_req_options, []))
    |> Req.request()
    |> case do
      {:ok, %{status: 200, body: body}} -> {:ok, body}
      {:ok, %{status: status, body: body}} -> {:error, {status, is_map(body) && body["error"]}}
      {:error, reason} -> {:error, {:network, reason}}
    end
  rescue
    e -> {:error, {:apple_key, Exception.message(e)}}
  end

  # Apple's client secret: an ES256 JWT signed with our .p8 key (OTP crypto, no library).
  @doc false
  def apple_client_secret(client_id) do
    apple = Application.get_env(:udo, :apple, [])
    now = System.os_time(:second)
    header = %{"alg" => "ES256", "kid" => apple[:key_id]}
    claims = %{"iss" => apple[:team_id], "iat" => now, "exp" => now + 300, "aud" => "https://appleid.apple.com", "sub" => client_id}
    signing_input = b64(Jason.encode!(header)) <> "." <> b64(Jason.encode!(claims))

    [entry | _] = :public_key.pem_decode(apple[:private_key])
    der = :public_key.sign(signing_input, :sha256, :public_key.pem_entry_decode(entry))
    {:"ECDSA-Sig-Value", r, s} = :public_key.der_decode(:"ECDSA-Sig-Value", der)

    signing_input <> "." <> b64(<<r::unsigned-big-size(256), s::unsigned-big-size(256)>>)
  end

  defp b64(data), do: Base.url_encode64(data, padding: false)
end
