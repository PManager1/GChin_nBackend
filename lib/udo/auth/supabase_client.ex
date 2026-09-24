defmodule Udo.Auth.SupabaseClient do
  @moduledoc """
  Supabase GoTrue API client for phone OTP authentication.
  """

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

    case Req.request(
           method: :post,
           url: "#{url}/auth/v1/otp",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{phone: e164_phone}),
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
  Verify an OTP code for the given phone number.
  """
  def verify_otp(phone, token) do
    config = config()
    url = Keyword.fetch!(config, :url)
    anon_key = Keyword.fetch!(config, :anon_key)
    e164_phone = format_phone(phone)

    case Req.request(
           method: :post,
           url: "#{url}/auth/v1/verify",
           headers: [
             {"apikey", anon_key},
             {"authorization", "Bearer #{anon_key}"},
             {"content-type", "application/json"}
           ],
           body: Jason.encode!(%{phone: e164_phone, token: token, type: "sms"}),
           receive_timeout: 30000
         ) do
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
end
