defmodule Udo.ProfileAPI do

  # 1. Define the module attribute at the top of the file
  @default_profile %{
    "name" => "",
    "avatar_url" => nil,
    "preferences" => %{}
  }

  @moduledoc """
  HTTP client for profile-related API calls.

  Uses `Req` (project guideline) to communicate with Supabase REST API.
  All data is stored in the profiles table.
  """

  @doc """
  Fetches the current user profile from Supabase.
  """
  # def fetch_profile(token) do
  #   user_id = extract_user_id(token)
  #   url = "#{api_base()}/profiles"

  def fetch_profile(user_id) when is_binary(user_id) and user_id != "" do
    url = "#{api_base()}/profiles?id=eq.#{user_id}&select=*"

    headers = [
      {"authorization", "Bearer #{supabase_apikey()}"},
      {"apikey", supabase_apikey()}
    ]

    case Req.get(url, headers: headers) do
      {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
        normalize_profile(profile)

      {:ok, %{status: status, body: profile} = _resp} when status in 200..299 and is_map(profile) ->
        normalize_profile(profile)

      _ ->
        @default_profile
    end
  end

  def fetch_profile(_), do: @default_profile

  #   headers = [
  #     {"authorization", "Bearer #{token}"},
  #     {"apikey", supabase_apikey()}
  #   ]

  #   case Req.get(url, headers: headers, params: [id: "eq.#{user_id}"]) do
  #     {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: profile} = _resp} when status in 200..299 ->
  #       if is_map(profile), do: {:ok, normalize_profile(profile)}, else: {:ok, default_profile()}

  #     _ ->
  #       {:ok, default_profile()}
  #   end
  # end

  @doc """
  Saves account profile information to Supabase.
  """


  # def save_profile(token, params) do
  #   IO.inspect(token, label: "SAVING PROFILE - TOKEN RECEIVED")
  #   user_id = extract_user_id(token)
  #   IO.inspect(user_id, label: "EXTRACTED USER ID")

  #   user_id = extract_user_id(token)
  #   url = "#{api_base()}/profiles?on_conflict=id"

  #   # Only allow fields that exist in your Supabase profiles table
  #   allowed_fields = ["first_name", "last_name", "email", "phone_number", "home_address"]

  #   body =
  #     params
  #     |> stringify_keys()
  #     |> Map.take(allowed_fields)
  #     |> Enum.reject(fn {_k, v} -> is_nil(v) end)
  #     |> Map.new()
  #     |> Map.put("id", user_id)

  #   headers = [
  #     {"authorization", "Bearer #{token}"},
  #     {"apikey", supabase_apikey()},
  #     {"content-type", "application/json"},
  #     {"prefer", "resolution=merge-duplicates,return=representation"}
  #   ]

  #   case Req.post(url, headers: headers, json: body) do
  #     {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: profile} = _resp}
  #     when status in 200..299 and is_map(profile) ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status}} when status in 200..299 ->
  #       {:ok, params}

  #     {:ok, %{status: 401}} ->
  #       {:error, "Session expired. Please log in again."}

  #     {:ok, %{body: error_body}} ->
  #       {:error, inspect(error_body)}

  #     {:error, error} ->
  #       {:error, inspect(error)}
  #   end
  # end



  # def save_profile(user_id, attrs) when is_binary(user_id) and user_id != "" do
  #   url = "#{api_base()}/profiles?id=eq.#{user_id}"

  #   headers = [
  #     {"authorization", "Bearer #{supabase_apikey()}"},
  #     {"apikey", supabase_apikey()},
  #     {"prefer", "return=representation"}
  #   ]

  #   # Use POST with upsert or PATCH depending on your Supabase setup, e.g.:
  #   case Req.patch(url, json: attrs, headers: headers) do
  #     {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: profile} = _resp} when status in 200..299 and is_map(profile) ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: body}} ->
  #       # If the row doesn't exist yet, insert it via POST
  #       case Req.post("#{api_base()}/profiles", json: Map.put(attrs, "id", user_id), headers: headers) do
  #         {:ok, %{status: s, body: [profile | _]}} when s in 200..299 -> {:ok, normalize_profile(profile)}
  #         {:ok, %{status: s, body: profile}} when s in 200..299 and is_map(profile) -> {:ok, normalize_profile(profile)}
  #         _ -> {:error, "Failed to save profile (status #{status}): #{inspect(body)}"}
  #       end

  #     {:error, reason} ->
  #       {:error, inspect(reason)}
  #   end
  # end



  # def save_profile(user_id, attrs) when is_binary(user_id) and user_id != "" do
  #   url = "#{api_base()}/profiles"

  #   headers = [
  #     {"authorization", "Bearer #{supabase_apikey()}"},
  #     {"apikey", supabase_apikey()},
  #     {"prefer", "resolution=merge-duplicates,return=representation"}
  #   ]

  #   payload = Map.put(attrs, "id", user_id)

  #   case Req.post(url, json: payload, headers: headers) do
  #     {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: profile} = _resp} when status in 200..299 and is_map(profile) ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: 204} = _resp} ->
  #       # If it returns 204 No Content, fetch the updated profile back
  #       {:ok, fetch_profile(user_id)}

  #     {:ok, %{status: status, body: body}} ->
  #       {:error, "Failed to save profile (status #{status}): #{inspect(body)}"}

  #     {:error, reason} ->
  #       {:error, inspect(reason)}
  #   end
  # end


  # def save_profile(user_id, attrs) when is_binary(user_id) and user_id != "" do
  #   url = "#{api_base()}/profiles"

  #   headers = [
  #     {"authorization", "Bearer #{supabase_apikey()}"},
  #     {"apikey", supabase_apikey()},
  #     {"prefer", "resolution=merge-duplicates,return=representation"}
  #   ]

  #   payload = Map.put(attrs, "id", user_id)

  #   # ADD THIS LINE TO INSPECT THE HTTP RESPONSE
  #   res = Req.post(url, json: payload, headers: headers)
  #   IO.inspect(res, label: "SUPABASE SAVE RESPONSE")

  #   case res do
  #     {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: status, body: profile} = _resp} when status in 200..299 and is_map(profile) ->
  #       {:ok, normalize_profile(profile)}

  #     {:ok, %{status: 204} = _resp} ->
  #       {:ok, fetch_profile(user_id)}

  #     {:ok, %{status: status, body: body}} ->
  #       {:error, "Failed to save profile (status #{status}): #{inspect(body)}"}

  #     {:error, reason} ->
  #       {:error, inspect(reason)}
  #   end
  # end


    def save_profile(user_id, attrs) when is_binary(user_id) and user_id != "" do
    url = "#{api_base()}/profiles"

    headers = [
      {"authorization", "Bearer #{supabase_apikey()}"},
      {"apikey", supabase_apikey()},
      {"prefer", "resolution=merge-duplicates,return=representation"}
    ]

    payload = %{
      "id" => user_id,
      "first_name" => Map.get(attrs, :first_name) || Map.get(attrs, "first_name", ""),
      "last_name" => Map.get(attrs, :last_name) || Map.get(attrs, "last_name", ""),
      "email" => Map.get(attrs, :email) || Map.get(attrs, "email", ""),
      "home_address" => Map.get(attrs, :home_address) || Map.get(attrs, "home_address", ""),
      "profile_image" => Map.get(attrs, :profile_image) || Map.get(attrs, "profile_image", "")
    }

    res = Req.post(url, json: payload, headers: headers)
    IO.inspect(res, label: "SUPABASE SAVE RESPONSE")

    case res do
      {:ok, %{status: status, body: [profile | _]} = _resp} when status in 200..299 ->
        {:ok, normalize_profile(profile)}

      {:ok, %{status: status, body: profile} = _resp} when status in 200..299 and is_map(profile) ->
        {:ok, normalize_profile(profile)}

      {:ok, %{status: 204} = _resp} ->
        {:ok, fetch_profile(user_id)}

      {:ok, %{status: status, body: body}} ->
        {:error, "Failed to save profile (status #{status}): #{inspect(body)}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end





  @doc """
  Initiates account deletion from Supabase.
  """
  def delete_account(token) do
    user_id = extract_user_id(token)
    url = "#{api_base()}/profiles"

    case Req.delete("#{url}",
           params: [id: "eq.#{user_id}"],
           headers: auth_headers(token),
           receive_timeout: 15000
         ) do
      {:ok, %{status: 200}} ->
        {:ok, "Account deletion initiated. You will receive a confirmation email."}

      {:ok, %{status: status} = resp} ->
        {:error, parse_error(resp, status)}

      {:error, reason} ->
        {:error, "Network error: #{inspect(reason)}"}
    end
  end

  # -- Internal helpers --

  # defp normalize_profile(profile) when is_map(profile) do
  #   profile
  #   |> Map.new(fn {k, v} ->
  #     case k do
  #       k
  #       when k in [
  #              :first_name,
  #              :last_name,
  #              :email,
  #              :phone_number,
  #              :home_address,
  #              :profile_image,
  #              :about,
  #              :handle,
  #              :service,
  #              :badges,
  #              :is_verified
  #            ] ->
  #         {k, to_string(v || "")}

  #       k when k in [:rating, :reviews_count, :years_experience, :flat_fee, :hourly_rate] ->
  #         {k, to_float(v)}

  #       :notifications ->
  #         {:notifications, Map.new(v || %{})}

  #       :privacy ->
  #         {:privacy, Map.new(v || %{})}

  #       _ ->
  #         {k, v}
  #     end
  #   end)
  # end

  defp normalize_profile(profile) when is_map(profile) do
    profile
    |> Map.new(fn {k, v} ->
      atom_key =
        try do
          if is_binary(k), do: String.to_existing_atom(k), else: k
        rescue
          _ -> k
        end

      case atom_key do
        :picture ->
          {:profile_image, to_string(v || "")}

        k
        when k in [
               :first_name,
               :last_name,
               :email,
               :phone_number,
               :home_address,
               :profile_image,
               :about,
               :handle,
               :is_verified
             ] ->
          {k, to_string(v || "")}

        :notifications ->
          {:notifications, Map.new(v || %{})}

        :privacy ->
          {:privacy, Map.new(v || %{})}

        _ ->
          {k, v}
      end
    end)
  end

  defp api_base do
    Application.get_env(:udo, :api_base, "https://vpunfymjuwypwbrrkroa.supabase.co/rest/v1")
  end

  defp supabase_config do
    Application.get_env(:udo, Udo.Supabase) ||
      raise RuntimeError,
            "No Supabase config found. Add config :udo, Udo.Supabase to config/config.exs"
  end

  defp supabase_apikey do
    config = supabase_config()
    Keyword.fetch!(config, :anon_key)
  end

  defp auth_headers(token) do
    config = supabase_config()
    anon_key = Keyword.fetch!(config, :anon_key)

    [
      {"apikey", anon_key},
      {"authorization", "Bearer #{token}"},
      {"prefer", "return=representation"}
    ]
  end

  defp extract_user_id(token) when is_binary(token) and token != "" do
    token
    |> String.split(".")
    |> Enum.at(1)
    |> decode_base64url()
    |> Jason.decode!()
    |> Map.get("sub", "")
  end

  defp extract_user_id(_), do: ""

  defp decode_base64url(encoded) do
    encoded
    |> String.replace("-", "+")
    |> String.replace("_", "/")
    |> pad_to_multiple_of_4()
    |> Base.decode64!(padding: true)
  end

  defp pad_to_multiple_of_4(string) do
    remainder = rem(String.length(string), 4)

    if remainder == 0 do
      string
    else
      string <> String.duplicate("=", 4 - remainder)
    end
  end

  # FIX (dead code): default_profile/0 is never used. Delete it.
  defp default_profile do
    %{
      first_name: "",
      last_name: "",
      email: "",
      phone_number: "",
      home_address: "",
      profile_image: "",
      is_verified: false,
      notifications: %{email: true, push: true, sms: false, marketing: true},
      privacy: %{profile_visibility: true, show_location: true, allow_messages: true},
      language: "en",
      currency: "usd",
      time_zone: "est"
    }
  end

  defp parse_error(%{body: body}, status) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{"message" => msg}} -> msg
      {:ok, %{"error" => msg}} -> msg
      {:ok, %{"code" => code}} -> "Error #{code}: #{body}"
      _ -> "Request failed with status #{status}: #{body}"
    end
  rescue
    _ -> "Request failed with status #{status}"
  end

  defp parse_error(%{body: body}, status) when is_map(body) do
    case Map.get(body, "message") || Map.get(body, "error") || to_string(body) do
      "" -> "Request failed with status #{status}"
      msg -> msg
    end
  end

  defp parse_error(_resp, status) do
    "Request failed with status #{status}"
  end

  # FIX (dead code): stringify_keys/1 is never used. Delete all 3 clauses.
  defp stringify_keys(map) when is_map(map) do
    map
    |> Enum.map(fn
      {key, val} when is_atom(key) -> {to_string(key), stringify_keys(val)}
      {key, val} when is_map(key) -> {stringify_keys(key), stringify_keys(val)}
      {key, val} -> {key, stringify_keys(val)}
    end)
    |> Map.new()
  end

  defp stringify_keys(val) when is_list(val) do
    Enum.map(val, &stringify_keys/1)
  end

  defp stringify_keys(val), do: val
end
