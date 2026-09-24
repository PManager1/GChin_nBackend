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
        :phone -> Udo.Auth.SupabaseClient.send_otp(normalized_id)
        :email -> Udo.Auth.SupabaseClient.send_otp_email(normalized_id)
      end

    case result do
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

  # ---- internals ----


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
