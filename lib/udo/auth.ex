defmodule Udo.Auth do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Auth.{OtpCode, LoginToken}

  @otp_ttl_seconds 300          # 5 minutes
  @otp_resend_cooldown_seconds 30
  @max_verify_attempts 5
  @login_token_ttl_seconds 60   # only needs to survive one redirect


  def send_otp(mode, identifier) when mode in [:phone, :email] do
  normalized_id = normalize(mode, identifier)

  case Udo.Auth.SupabaseClient.send_otp(normalized_id) do
    {:ok, _} -> {:ok, :sent}
    {:error, reason} -> {:error, reason}
    end
  end


  def verify_otp(mode, identifier, code) when mode in [:phone, :email] do
    normalized_id = normalize(mode, identifier)

    case Udo.Auth.SupabaseClient.verify_otp(normalized_id, code) do
      {:ok, %{access_token: _token, user: _supabase_user}} ->
        # Call your existing 2-argument find_or_create_user
        local_user = find_or_create_user(mode, normalized_id)

        {:ok, issue_login_token(local_user)}

      {:error, reason} ->
        {:error, reason || :invalid_code}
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
      user = Udo.Repo.get!(Udo.Accounts.User, login_token.user_id)

      # Log the authenticated user straight to your terminal
      require Logger
      Logger.info("Successfully authenticated user: #{inspect(user)}")

      {:ok, user}
  end
end


  def generate_session_token(user) do
    Udo.Accounts.generate_user_session_token(user)
  end



  def generate_user_session_token(user) do
    # Ensure this uses Udo.Repo, not Udo.Repo
    {token, user_token} = Udo.Accounts.UserToken.build_session_token(user)
    Udo.Repo.insert!(user_token)
    token
  end



  # in Udo.Auth
  def generate_session_token(user) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    user |> Ecto.Changeset.change(session_token: token) |> Repo.update!()
    token
  end

  def get_user_by_session_token(token), do: Repo.get_by(Udo.Accounts.User, session_token: token)

  def logout(user), do: user |> Ecto.Changeset.change(session_token: nil) |> Repo.update()

  # ---- internals ----

  defp check_resend_cooldown(identifier, mode) do
    recent =
      OtpCode
      |> where([o], o.identifier == ^identifier and o.mode == ^to_string(mode))
      |> order_by([o], desc: o.inserted_at)
      |> limit(1)
      |> Repo.one()

    cooldown_until =
      recent && DateTime.add(recent.inserted_at, @otp_resend_cooldown_seconds, :second)

    if recent && DateTime.compare(cooldown_until, DateTime.utc_now()) == :gt do
      {:error, :rate_limited}
    else
      :ok
    end
  end

  defp generate_code, do: Enum.random(100_000..999_999) |> Integer.to_string()
  defp hash_code(code), do: :crypto.hash(:sha256, code) |> Base.encode16()

  defp normalize(:email, email), do: String.downcase(String.trim(email))
  defp normalize(:phone, phone), do: String.replace(phone, ~r/[^\d]/, "")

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



  def find_or_create_user(mode, identifier) do
    case Udo.Repo.get_by(Udo.Accounts.User, [{mode, identifier}]) do
      nil ->
        changeset_func = case mode do
          :phone -> &Udo.Accounts.User.phone_changeset/2
          :email -> &Udo.Accounts.User.email_changeset/2
        end

        %Udo.Accounts.User{}
        |> changeset_func.(%{mode => identifier})
        |> Udo.Repo.insert!()

      user ->
        user
    end
  end


  defp deliver(:phone, phone, code) do
    # Stub: hook up to your SMS provider here (e.g., Twilio)
    require Logger
    Logger.info("Sending OTP #{code} to phone #{phone}")
  end

  defp deliver(:email, email, code) do
    # Stub: hook up to Udo.Mailer here
    require Logger
    Logger.info("Sending OTP #{code} to email #{email}")
  end
end
