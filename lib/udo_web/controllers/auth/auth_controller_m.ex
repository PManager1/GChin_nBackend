defmodule UdoWeb.Api.AuthControllerM do
  use UdoWeb, :controller

  require Logger

  @too_many_wrong "Too many wrong codes. Please try again in an hour."

  def send_otp(conn, %{"mode" => mode, "identifier" => identifier}) when mode in ["phone", "email"] and is_binary(identifier) do
    ip = client_ip(conn)
    # IP only, never the phone. Lets us check on gigalixir that each user gets their own IP.
    Logger.info("[otp] send-otp from ip=#{ip}")

    with :ok <- Udo.Auth.rate_limit_ip(ip),
         {:ok, :sent} <- Udo.Auth.send_otp(mode, identifier) do
      json(conn, %{success: true})
    else
      {:error, :rate_limited} ->
        conn
        |> put_status(:too_many_requests)
        |> json(%{success: false, message: "Too many codes. Please try again in an hour."})

      {:error, :unsupported_phone} ->
        conn
        |> put_status(:bad_request)
        |> json(%{success: false, message: "Please use a US phone number."})

      {:error, _reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{success: false, message: "Could not send code."})
    end
  end

  # def send_otp(conn, %{"mode" => mode, "identifier" => identifier}) when mode in ["phone", "email"] do
  #   case Udo.Auth.send_otp(mode, identifier) do
  #     {:ok, :sent} ->
  #       json(conn, %{success: true})
  #     ...
  #   end
  # end

def send_otp(conn, _params) do
  conn
  |> put_status(:unprocessable_entity)
  |> json(%{success: false, message: "Invalid mode."})
end



  def verify_otp(conn, %{"mode" => mode, "identifier" => identifier, "code" => code})
      when mode in ["phone", "email"] and is_binary(identifier) and is_binary(code) do
    mode = if mode == "phone", do: :phone, else: :email

    with {:ok, login_token} <- Udo.Auth.verify_otp(mode, identifier, code),
         {:ok, user} <- Udo.Auth.exchange_login_token(login_token) do
      # session_token = Udo.Accounts.generate_user_session_token(user, "mobile")
      session_token = Udo.Accounts.generate_user_session_token(user)
      json(conn, %{success: true, session_token: session_token, user_id: user.id})
    else
      {:error, :rate_limited} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Too many attempts."})

      {:error, :too_many_attempts} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: @too_many_wrong})

      {:error, :expired} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Code expired."})

      {:error, reason} when is_binary(reason) ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: reason})

      {:error, _reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid code."})
    end
  end



  def verify_otp(conn, _params) do
    conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid request."})
  end

  def logout(conn, _params) do
    Udo.Auth.logout(conn.assigns[:session_token])

    if user = conn.assigns[:current_user] do
      # Close this user's live chat sockets (UdoWeb.UserSocket.id/1).
      UdoWeb.Endpoint.broadcast("user_socket:#{user.id}", "disconnect", %{})
      # A logged-out worker is offline: no more offers.
      Udo.Orders.set_online(user.id, false)
    end

    json(conn, %{success: true})
  end

  # ---- Google / Apple (apps). Each login reply has the same shape as verify-otp. ----

  @doc "POST /api/v1/auth/id-token: native Sign in with Apple (iOS)."
  def id_token(conn, %{"provider" => "apple", "id_token" => id_token, "nonce" => nonce} = params)
      when is_binary(id_token) and is_binary(nonce) do
    with true <- Udo.Auth.social_enabled?() || {:error, :disabled},
         {:ok, user} <- Udo.Auth.id_token_login("apple", id_token, nonce, Map.take(params, ["first_name", "last_name"])) do
      session_reply(conn, user)
    else
      {:error, reason} ->
        Logger.warning("[auth] apple id-token login failed: #{inspect(reason)}")
        fail(conn, :unauthorized, "Apple sign-in failed. Please try again.")
    end
  end

  def id_token(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  @doc "POST /api/v1/auth/exchange: the app's one-time login from the browser flow + its PKCE verifier."
  def exchange(conn, %{"login_token" => token, "app_verifier" => verifier}) do
    case Udo.Auth.exchange_app_login(token, verifier) do
      {:ok, user} -> session_reply(conn, user)
      {:error, _} -> fail(conn, :unauthorized, "Sign-in expired. Please try again.")
    end
  end

  def exchange(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  @doc "POST /api/v1/auth/oauth-ticket {provider, mode: link|delete, client}: browser URL for linking or confirming delete."
  def oauth_ticket(conn, %{"provider" => provider, "mode" => mode, "client" => client})
      when provider in ["google", "apple"] and mode in ["link", "delete"] do
    ticket = Udo.Auth.oauth_ticket(conn.assigns.current_user, mode)
    query = URI.encode_query(%{client: client, mode: mode, ticket: ticket})
    json(conn, %{success: true, url: "#{UdoWeb.Endpoint.url()}/auth/oauth/#{provider}?#{query}"})
  end

  def oauth_ticket(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  # ---- Phone step (checkout, shopper onboarding, settings) ----

  @doc "POST /api/v1/auth/phone/send {phone}"
  def phone_send(conn, %{"phone" => phone}) when is_binary(phone) do
    case Udo.Auth.send_phone_code(conn.assigns.current_user, phone) do
      {:ok, _phone} -> json(conn, %{success: true})
      {:error, :rate_limited} -> fail(conn, :too_many_requests, "Too many codes. Please try again in an hour.")
      {:error, :unsupported_phone} -> fail(conn, :bad_request, "Please use a US phone number.")
      {:error, _} -> fail(conn, :unprocessable_entity, "Could not send code.")
    end
  end

  def phone_send(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  @doc """
  POST /api/v1/auth/phone/verify {phone, code, purpose: "checkout" | "change"}
  status "saved", or (checkout) "belongs_to_other" with a merge_token for /auth/phone/merge.
  """
  def phone_verify(conn, %{"phone" => phone, "code" => code} = params) when is_binary(phone) and is_binary(code) do
    purpose = if params["purpose"] == "change", do: :change, else: :checkout

    case Udo.Auth.verify_phone_code(conn.assigns.current_user, phone, code, purpose) do
      {:ok, :saved, user} ->
        json(conn, %{success: true, status: "saved", phone: user.phone})

      {:ok, :belongs_to_other, merge_token} ->
        json(conn, %{
          success: true,
          status: "belongs_to_other",
          merge_token: merge_token,
          message: "You already have an account with this number. We'll use that one."
        })

      {:error, :phone_taken} ->
        fail(conn, :conflict, "This number is used by another account.")

      {:error, :unsupported_phone} ->
        fail(conn, :bad_request, "Please use a US phone number.")

      {:error, :too_many_attempts} ->
        fail(conn, :too_many_requests, @too_many_wrong)

      {:error, _} ->
        fail(conn, :unprocessable_entity, "Invalid code.")
    end
  end

  def phone_verify(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  @doc "POST /api/v1/auth/phone/merge {merge_token}: switch to the account that owns the phone."
  def phone_merge(conn, %{"merge_token" => token}) do
    old_user = conn.assigns.current_user

    case Udo.Auth.merge_accounts(old_user, token) do
      {:ok, status, user, session_token} ->
        # The old login is gone (merged) or no longer used: close its live sockets.
        UdoWeb.Endpoint.broadcast("user_socket:#{old_user.id}", "disconnect", %{})

        json(conn, %{
          success: true,
          status: Atom.to_string(status),
          session_token: session_token,
          user_id: user.id,
          message: if(status == :kept_both, do: kept_both_message())
        })

      {:error, _} ->
        fail(conn, :unprocessable_entity, "This step expired. Please enter your phone again.")
    end
  end

  def phone_merge(conn, _params), do: fail(conn, :unprocessable_entity, "Invalid request.")

  # ---- Connected logins + delete account ----

  @doc "GET /api/v1/auth/logins: {phone, google, apple, link_pending}"
  def logins(conn, _params) do
    case Udo.Auth.list_logins(conn.assigns.current_user) do
      {:ok, logins} -> json(conn, Map.put(logins, :success, true))
      {:error, _} -> fail(conn, :service_unavailable, "Could not load your logins right now.")
    end
  end

  @doc "DELETE /api/v1/auth/logins/:provider (needs a phone check in the last 15 minutes)"
  def unlink(conn, %{"provider" => provider}) when provider in ["google", "apple"] do
    case Udo.Auth.unlink_login(conn.assigns.current_user, provider) do
      :ok -> json(conn, %{success: true})
      {:error, :last_login} -> fail(conn, :conflict, "This is your only way to log in, so it can't be removed.")
      {:error, :needs_phone_check} -> fail(conn, :forbidden, "needs_phone_check")
      {:error, :not_connected} -> fail(conn, :not_found, "Not connected.")
      {:error, _} -> fail(conn, :service_unavailable, "Could not remove it right now.")
    end
  end

  def unlink(conn, _params), do: fail(conn, :not_found, "Unknown login.")

  @doc """
  DELETE /api/v1/account {confirm: "DELETE", apple_authorization_code?, apple_client_id?}
  Apple users send a fresh authorization code (iOS) so we can revoke our Apple access.
  """
  def delete_account(conn, %{"confirm" => "DELETE"} = params) do
    user = conn.assigns.current_user

    opts = [
      apple_authorization_code: params["apple_authorization_code"],
      apple_client_id: params["apple_client_id"]
    ]

    case Udo.Auth.delete_account(user, opts) do
      :ok ->
        UdoWeb.Endpoint.broadcast("user_socket:#{user.id}", "disconnect", %{})
        json(conn, %{success: true})

      {:error, :active_order} ->
        fail(conn, :conflict, "You can delete your account after your current order is delivered.")

      {:error, :delete_failed} ->
        fail(conn, :service_unavailable, "We couldn't delete your account. Please try again.")
    end
  end

  def delete_account(conn, _params), do: fail(conn, :unprocessable_entity, "Please confirm by typing DELETE.")

  defp kept_both_message do
    case Udo.support_email() do
      nil -> "Your other account has data. Please contact us to join them."
      email -> "Your other account has data. Please email #{email} to join them."
    end
  end

  defp session_reply(conn, user) do
    json(conn, %{success: true, session_token: Udo.Accounts.generate_user_session_token(user), user_id: user.id})
  end

  defp fail(conn, status, message) do
    conn |> put_status(status) |> json(%{success: false, message: message})
  end

  # Behind gigalixir's load balancer, conn.remote_ip is the balancer. It appends the real
  # client IP as the LAST x-forwarded-for entry (earlier entries can be faked by the client).
  defp client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [value | _] -> value |> String.split(",") |> List.last() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end



end
