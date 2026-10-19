defmodule Udo.Auth.SupabaseClient do
  @moduledoc """
  Supabase GoTrue API client for phone OTP authentication.
  """

  require Logger

  @doc """
  Returns the Supabase configuration from application env.
  """
  def config do
    Application.get_env(:udo, Udo.Supabase) ||
      raise RuntimeError,
            "No Supabase config found. Add config :udo, Udo.Supabase to config/config.exs"
  end

  @doc """
  Send an OTP to the given phone number.
  """
  def send_otp(phone) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)
    e164_phone = format_phone(phone)

    case Req.request([
           method: :post,
           url: "#{url}/auth/v1/otp",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{phone: e164_phone}),
           receive_timeout: 30000
         ] ++ req_options()) do
      {:ok, %{status: 200}} ->
        {:ok, %{token_sent: true, phone: phone}}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, "OTP timed out. Please try again."}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, "Network error: #{inspect(reason)}. Please check your connection."}

      {:error, _reason} ->
        {:error, "Network error. Please check your connection."}
    end
  end

  @doc """
  Verify an OTP code for the given phone number.
  """
  def verify_otp(phone, token) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)
    e164_phone = format_phone(phone)

    case Req.request([
           method: :post,
           url: "#{url}/auth/v1/verify",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{phone: e164_phone, token: token, type: "sms"}),
           receive_timeout: 30000
         ] ++ req_options()) do
      {:ok, %{status: 200, body: body}} when is_map(body) ->
        user = Map.get(body, "user", %{})
        user_id = Map.get(user, "id")
        metadata = Map.get(user, "user_metadata", %{}) || %{}
        app_metadata = Map.get(user, "app_metadata", %{}) || %{}

        full_name =
          Map.get(metadata, "full_name") ||
            Map.get(metadata, "name") ||
            Map.get(app_metadata, "full_name") ||
            Map.get(user, "full_name") ||
            Map.get(user, "name") ||
            "User"

        {first_name, last_name} =
          case String.split(full_name, " ", parts: 2) do
            [first] ->
              {first, ""}

            [first, last] ->
              {first, last}

            _ ->
              {"User", ""}
          end

        user_phone = Map.get(user, "phone", phone)

        {:ok,
         %{
           access_token: Map.get(body, "access_token", ""),
           # Kept (encrypted) only for linking Google/Apple later; see Udo.Auth.
           refresh_token: Map.get(body, "refresh_token"),
           user: %{
             id: user_id,
             name: full_name,
             first_name: first_name,
             last_name: last_name,
             phone: user_phone
           }
         }}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, _reason} ->
        {:error, "Verification failed. Please try again."}
    end
  end

  @doc """
  Resend an OTP to the given phone number.
  """
  def resend_otp(phone) do
    send_otp(phone)
  end

  @doc """
  Send an OTP to the given phone number with user metadata.
  The metadata is stored in the user's `user_metadata` field on creation.
  """
  def send_otp_with_metadata(phone, user_metadata) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)
    e164_phone = format_phone(phone)

    case Req.request(
           method: :post,
           url: "#{url}/auth/v1/otp",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{phone: e164_phone, user_metadata: user_metadata}),
           receive_timeout: 30000
         ) do
      {:ok, %{status: 200}} ->
        {:ok, %{token_sent: true, phone: phone}}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, "OTP timed out. Please try again."}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, "Network error: #{inspect(reason)}. Please check your connection."}

      {:error, _reason} ->
        {:error, "Network error. Please check your connection."}
    end
  end

  @doc """
  Send an OTP to the given email address.
  """
  def send_otp_email(email) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)

    case Req.request(
           method: :post,
           url: "#{url}/auth/v1/otp",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{email: email, create_user: true}),
           receive_timeout: 15000
         ) do
      {:ok, %{status: 200}} ->
        {:ok, %{token_sent: true, email: email}}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, _reason} ->
        {:error, "Network error. Please check your connection."}
    end
  end

  @doc """
  Verify an OTP code sent to the given email address.
  """
  def verify_otp_email(email, token) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)

    case Req.request(
           method: :post,
           url: "#{url}/auth/v1/verify",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{email: email, token: token, type: "email"}),
           receive_timeout: 15000
         ) do
      {:ok, %{status: 200, body: body}} when is_map(body) ->
        user = Map.get(body, "user", %{})

        {:ok,
         %{
           access_token: Map.get(body, "access_token", ""),
           user: %{
             id: Map.get(user, "id"),
             email: Map.get(user, "email", email)
           }
         }}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, _reason} ->
        {:error, "Verification failed. Please try again."}
    end
  end

  @doc """
  Get user profile by access token.
  """
  def get_user_by_token(token) do
    config = config()
    url = Keyword.fetch!(config, :url)

    case Req.get(
           "#{url}/auth/v1/user",
           headers: [
             {"apikey", Keyword.fetch!(config, :anon_key)},
             {"authorization", "Bearer #{token}"}
           ],
           receive_timeout: 15000
         ) do
      {:ok, response} ->
        %{status: status, body: body} = response

        case status do
          200 ->
            user =
              case body do
                binary when is_binary(binary) ->
                  case Jason.decode(binary) do
                    {:ok, parsed} when is_map(parsed) -> parsed
                    _ -> %{}
                  end

                map when is_map(map) ->
                  map

                _ ->
                  %{}
              end

            user_id = Map.get(user, "id") || Map.get(user, :id)

            metadata =
              Map.get(user, "user_metadata", %{}) || Map.get(user, :user_metadata, %{}) || %{}

            app_metadata =
              Map.get(user, "app_metadata", %{}) || Map.get(user, :app_metadata, %{}) || %{}

            full_name =
              Map.get(metadata, "full_name") ||
                Map.get(metadata, "name") ||
                Map.get(app_metadata, "full_name") ||
                Map.get(user, "full_name") ||
                Map.get(user, "name") ||
                "User"

            user_phone = Map.get(user, "phone", "")

            {:ok,
             %{
               access_token: token,
               user: %{
                 id: user_id,
                 name: full_name,
                 phone: user_phone
               }
             }}

          status ->
            {:error, "Failed to fetch user: status #{status}, body: #{inspect(body)}"}
        end

      {:error, reason} ->
        {:error, "Request failed: #{inspect(reason)}"}
    end
  end

  @doc """
  Format a phone number to E.164 format (+1 + 10 digits).
  """
  # @spec format_phone(String.t()) :: String.t()
  # def format_phone(phone) do
  #   digits = String.replace(phone, ~r/\D/, "")
  #   last10 = String.slice(digits, -10, 10)
  #   "+1#{last10}"
  # end

  def format_phone(phone) do
    cleaned = String.trim(phone)

    cond do
      String.starts_with?(cleaned, "+") ->
        # already has a country code — just strip non-digit junk except the leading +
        "+" <> (cleaned |> String.replace(~r/\D/, ""))

      true ->
        # no country code provided — assume US as a fallback default
        digits = String.replace(cleaned, ~r/\D/, "")
        last10 = String.slice(digits, -10, 10)
        "+1#{last10}"
    end
  end

  # defp parse_error(%{body: body}, status) when is_binary(body) do
  #   case Jason.decode(body) do
  #     {:ok, %{"message" => msg}} -> msg
  #     {:ok, %{"error" => msg}} -> msg
  #     {:ok, %{"code" => "otp_expired"}} -> "Invalid code. Please try again."
  #     {:ok, %{"code" => "rate_limited"}} -> "Too many attempts. Please wait."
  #     {:ok, %{"code" => code}} -> "Error #{code}: #{body}"
  #     _ -> "Request failed with status #{status}: #{body}"
  #   end
  # rescue
  #   _ -> "Request failed with status #{status}"
  # end
    defp parse_error(%{body: body}, status) when is_binary(body) do
      case Jason.decode(body) do
        {:ok, %{"error_code" => "otp_expired"}} ->
          "Invalid or expired code. Please request a new one."

        {:ok, %{"code" => "otp_expired"}} ->
          "Invalid or expired code. Please request a new one."

        {:ok, %{"msg" => msg}} when is_binary(msg) ->
          msg

        {:ok, %{"message" => msg}} when is_binary(msg) ->
          msg

        {:ok, %{"error" => msg}} when is_binary(msg) ->
          msg

        {:ok, %{"code" => "rate_limited"}} ->
          "Too many attempts. Please wait."

        {:ok, map} when is_map(map) ->
          Map.get(map, "msg") || Map.get(map, "message") || "Request failed with status #{status}"

        _ ->
          "Request failed with status #{status}"
      end
    rescue
      _ -> "Request failed with status #{status}"
    end

  defp parse_error(%{body: body}, status) when is_map(body) do
      Map.get(body, "message") ||
        Map.get(body, "msg") ||
        Map.get(body, "error") ||
        Map.get(body, "error_code") ||
        "Request failed with status #{status}"
    end

  defp parse_error(_resp, status) do
    "Request failed with status #{status}"
  end

  # Tests stub Supabase with Req.Test via `config :udo, :supabase_req_options`.
  defp req_options, do: Application.get_env(:udo, :supabase_req_options, [])

  # ---- Google / Apple sign-in, linking and admin calls ----
  # Supabase is only ever called from this file. Callers get plain maps back, keyed by
  # Supabase's user id (which is also our users.id).

  @doc "Where the browser goes to start a Google/Apple login (PKCE, S256)."
  def authorize_url(provider, redirect_to, code_challenge) do
    query =
      URI.encode_query(%{
        "provider" => provider,
        "redirect_to" => redirect_to,
        "code_challenge" => code_challenge,
        "code_challenge_method" => "s256"
      })

    "#{base_url()}/auth/v1/authorize?#{query}"
  end

  @doc "Swaps the callback's code plus our PKCE verifier for a session."
  def exchange_pkce(auth_code, code_verifier),
    do: token_request("pkce", %{auth_code: auth_code, code_verifier: code_verifier})

  @doc "Native Apple (iOS): Supabase checks the ID token's signature, audience and nonce."
  def sign_in_id_token(provider, id_token, nonce),
    do: token_request("id_token", %{provider: provider, id_token: id_token, nonce: nonce})

  @doc "A fresh session from a refresh token (each refresh token works once)."
  def refresh_session(refresh_token), do: token_request("refresh_token", %{refresh_token: refresh_token})

  @doc "Where the browser goes to link Google/Apple to the user owning `access_token`."
  def link_identity_url(access_token, provider, redirect_to, code_challenge) do
    query =
      URI.encode_query(%{
        "provider" => provider,
        "redirect_to" => redirect_to,
        "code_challenge" => code_challenge,
        "code_challenge_method" => "s256",
        "skip_http_redirect" => "true"
      })

    case send_request(:get, "/auth/v1/user/identities/authorize?#{query}", anon_key(), access_token) do
      {:ok, %{"url" => url}} when is_binary(url) -> {:ok, url}
      {:ok, _} -> {:error, :no_url}
      error -> error
    end
  end

  @doc "Removes one login (identity) from the user owning `access_token`."
  def unlink_identity(access_token, identity_id) do
    with {:ok, _} <- send_request(:delete, "/auth/v1/user/identities/#{identity_id}", anon_key(), access_token),
         do: :ok
  end

  @doc "Admin: a user with their logins (identities)."
  def admin_get_user(id) do
    with {:ok, body} <- admin(:get, "/auth/v1/admin/users/#{id}"), do: {:ok, parse_user(body)}
  end

  @doc "Admin: e.g. `%{phone: \"+1...\", phone_confirm: true}`."
  def admin_update_user(id, attrs) do
    with {:ok, _} <- admin(:put, "/auth/v1/admin/users/#{id}", attrs), do: :ok
  end

  @doc "Admin: deletes Supabase's user. Already gone counts as done."
  def admin_delete_user(id) do
    case admin(:delete, "/auth/v1/admin/users/#{id}") do
      {:ok, _} -> :ok
      {:error, :not_found} -> :ok
      error -> error
    end
  end

  defp token_request(grant_type, body) do
    with {:ok, resp} <-
           send_request(:post, "/auth/v1/token?grant_type=#{grant_type}", anon_key(), anon_key(), body, log_as: "token #{grant_type}"),
         do: {:ok, parse_session(resp)}
  end

  defp parse_session(body) do
    %{
      access_token: body["access_token"],
      refresh_token: body["refresh_token"],
      provider_token: body["provider_token"],
      provider_refresh_token: body["provider_refresh_token"],
      user: parse_user(body["user"] || %{})
    }
  end

  @doc false
  def parse_user(user) do
    meta = user["user_metadata"] || %{}
    {first, last} = split_name(meta["full_name"] || meta["name"])

    %{
      id: user["id"],
      email: blank_to_nil(user["email"]),
      # Supabase stores phones without the "+"
      phone: user["phone"] |> blank_to_nil() |> then(&(&1 && "+" <> String.trim_leading(&1, "+"))),
      first_name: blank_to_nil(meta["given_name"]) || first,
      last_name: blank_to_nil(meta["family_name"]) || last,
      identities:
        for i <- user["identities"] || [] do
          %{id: i["identity_id"] || i["id"], provider: i["provider"], email: get_in(i, ["identity_data", "email"])}
        end
    }
  end

  defp split_name(name) when is_binary(name) do
    case name |> String.trim() |> String.split(" ", parts: 2) do
      [""] -> {nil, nil}
      [first] -> {first, nil}
      [first, last] -> {first, last}
    end
  end

  defp split_name(_), do: {nil, nil}

  defp blank_to_nil(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: v)
  defp blank_to_nil(_), do: nil

  defp admin(method, path, body \\ nil) do
    case Application.get_env(:udo, :social_auth, [])[:service_role_key] do
      key when is_binary(key) and key != "" -> send_request(method, path, key, key, body)
      _ -> {:error, :no_service_role_key}
    end
  end

  # Tokens are never logged. Errors carry Supabase's error code (e.g. "phone_exists").
  # `log_as:` logs Supabase's own explanation of a failure (e.g. "Unacceptable audience in
  # id_token: [...]"); its short error code alone ("invalid request") hides the reason.
  # Only for calls whose messages never include phones, codes or tokens.
  defp send_request(method, path, apikey, bearer, body \\ nil, opts \\ []) do
    [
      method: method,
      url: base_url() <> path,
      headers: [{"apikey", apikey}, {"authorization", "Bearer " <> bearer}],
      receive_timeout: 15_000
    ]
    |> then(&if(body, do: Keyword.put(&1, :json, body), else: &1))
    |> Keyword.merge(req_options())
    |> Req.request()
    |> case do
      {:ok, %{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %{status: 404}} -> {:error, :not_found}
      {:ok, %{status: status, body: body}} ->
        if label = opts[:log_as], do: Logger.warning("[supabase] #{label} failed: #{status} #{error_text(body)}")
        {:error, {status, error_code(body)}}
      {:error, reason} -> {:error, {:network, reason}}
    end
  end

  defp error_code(%{} = body), do: body["error_code"] || body["code"] || body["error"]
  defp error_code(_), do: nil

  defp error_text(%{} = body), do: body["error_description"] || body["msg"] || body["message"] || inspect(error_code(body))
  defp error_text(body), do: inspect(body)

  defp base_url, do: Keyword.fetch!(config(), :url)
  defp anon_key, do: Keyword.fetch!(config(), :anon_key)
end
