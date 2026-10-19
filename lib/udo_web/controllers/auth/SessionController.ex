defmodule UdoWeb.SessionController do
  use UdoWeb, :controller

  require Logger

  alias Udo.Auth

  @methods ~w(phone google apple)

  def create(conn, %{"login_token" => login_token} = params) do
    case Udo.Auth.exchange_login_token(login_token) do
      {:ok, user} ->
        method = if params["method"] in @methods, do: params["method"], else: "phone"

        conn
        |> put_session(:user_token, Udo.Auth.generate_session_token(user))
        |> configure_session(renew: true)
        |> redirect(to: with_param(safe_return_to(params["return_to"]) || home_for(user), "signed_in", method))

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Login session expired, please try again.")
        |> redirect(to: ~p"/")
    end
  end

  # "Switch account" in the /merchant setup box logs out and comes back to the same link.
  def delete(conn, params) do
    # Delete the token row too, so the old cookie stops working everywhere.
    Udo.Auth.logout(get_session(conn, :user_token))

    conn
    |> configure_session(drop: true)
    |> redirect(to: safe_return_to(params["return_to"]) || ~p"/")
  end

  # ---- Google / Apple browser flow (web, iOS Google, Android) ----
  #
  # GET /auth/oauth/:provider?client=web|ic|ip|ac|ap&mode=login|link|delete
  #   login (apps): &app_challenge=<sha256 of the app's secret, base64url>
  #   link/delete:  &ticket=<from Udo.Auth.oauth_ticket/2>
  #   web:          &return_to=/checkout
  # Our PKCE verifier waits in the signed session cookie until Supabase sends the
  # browser back to /auth/oauth/callback.

  def oauth_start(conn, %{"provider" => provider} = params) do
    client = params["client"] || "web"
    mode = params["mode"] || "login"

    with true <- (Auth.social_enabled?() and provider in Auth.providers()) || :not_found,
         :ok <- check_client(client, mode, params["app_challenge"]),
         {:ok, user_id} <- ticket_user(mode, params["ticket"]),
         verifier = Auth.new_pkce_verifier(),
         {:ok, url} <- start_url(mode, user_id, provider, Auth.pkce_challenge(verifier)) do
      # Only the address Supabase should send the browser back to. If it isn't in Supabase's
      # Redirect URLs list, Supabase falls back to its Site URL (that's how logins once
      # ended up on localhost:3000).
      Logger.info("[oauth] #{mode} #{provider} start, callback #{callback_url()}")

      conn
      |> put_session(:oauth, %{
        "v" => verifier,
        "provider" => provider,
        "client" => client,
        "mode" => mode,
        "user" => user_id,
        "app_challenge" => params["app_challenge"],
        "return_to" => safe_return_to(params["return_to"])
      })
      |> redirect(external: url)
    else
      :not_found ->
        conn |> put_status(:not_found) |> text("Not found")

      {:error, reason} ->
        fail(conn, %{"client" => client, "return_to" => safe_return_to(params["return_to"])}, reason)
    end
  end

  def oauth_callback(conn, params) do
    oauth = get_session(conn, :oauth)
    conn = delete_session(conn, :oauth)

    with %{"v" => verifier} <- oauth || {:error, :no_flow},
         code when is_binary(code) <- params["code"] || {:error, params["error_description"] || :cancelled},
         {:ok, session} <- Auth.exchange_code(code, verifier) do
      finish(conn, oauth["mode"], oauth, session)
    else
      {:error, reason} -> fail(conn, oauth || %{}, reason)
    end
  end

  defp finish(conn, "login", oauth, session) do
    provider = oauth["provider"]

    case {Auth.oauth_login(session), Auth.app_scheme(oauth["client"])} do
      {{:error, reason}, _} ->
        fail(conn, oauth, reason)

      {{:ok, user}, nil} ->
        conn
        |> put_session(:user_token, Auth.generate_session_token(user))
        |> configure_session(renew: true)
        |> redirect(to: with_param(oauth["return_to"] || home_for(user), "signed_in", provider))

      {{:ok, user}, scheme} ->
        token = Auth.app_login_token(user, oauth["app_challenge"])
        redirect(conn, external: "#{scheme}://auth?" <> URI.encode_query(%{login_token: token, method: provider}))
    end
  end

  defp finish(conn, "link", %{"user" => user_id} = oauth, %{user: %{id: user_id}}) do
    Auth.clear_link_pending(user_id)
    done(conn, oauth, "linked", oauth["provider"], "#{String.capitalize(oauth["provider"])} is connected.")
  end

  defp finish(conn, "delete", %{"user" => user_id} = oauth, %{user: %{id: user_id}} = session) do
    user = Udo.Repo.get!(Udo.Accounts.User, user_id)

    case Auth.delete_account(user, apple_refresh_token: oauth["provider"] == "apple" && session.provider_refresh_token) do
      :ok ->
        UdoWeb.Endpoint.broadcast("user_socket:#{user_id}", "disconnect", %{})
        conn = if Auth.app_scheme(oauth["client"]), do: conn, else: configure_session(conn, drop: true)
        done(conn, Map.put(oauth, "return_to", "/"), "deleted", "1", "Your account has been deleted.")

      {:error, reason} ->
        fail(conn, oauth, reason)
    end
  end

  # Signed in to a different Google/Apple account than the one being linked or confirmed.
  defp finish(conn, _mode, oauth, _session), do: fail(conn, oauth, :wrong_account)

  defp done(conn, oauth, key, value, flash) do
    case Auth.app_scheme(oauth["client"]) do
      nil -> conn |> put_flash(:info, flash) |> redirect(to: with_param(oauth["return_to"] || "/", key, value))
      scheme -> redirect(conn, external: "#{scheme}://auth?" <> URI.encode_query(%{key => value}))
    end
  end

  defp fail(conn, oauth, reason) do
    Logger.warning("[oauth] #{oauth["mode"] || "login"} failed: #{inspect(reason)}")
    message = message(reason)

    case Auth.app_scheme(oauth["client"]) do
      nil -> conn |> put_flash(:error, message) |> redirect(to: oauth["return_to"] || "/")
      scheme -> redirect(conn, external: "#{scheme}://auth?" <> URI.encode_query(%{error: message}))
    end
  end

  defp message(:active_order), do: "You can delete your account after your current order is delivered."
  defp message(:delete_failed), do: "We couldn't delete your account. Please try again."
  defp message(:wrong_account), do: "That's a different account. Please pick the one you use here."
  defp message(:needs_phone_check), do: "Please confirm your phone number first, then try again."
  defp message(:cancelled), do: "Sign-in was cancelled."
  defp message(_), do: "Sign-in didn't work. Please try again."

  defp check_client("web", _mode, _challenge), do: :ok

  defp check_client(client, mode, challenge) do
    cond do
      is_nil(Auth.app_scheme(client)) -> {:error, :unknown_client}
      mode == "login" and not (is_binary(challenge) and challenge =~ ~r/^[A-Za-z0-9_-]{43}$/) -> {:error, :no_app_challenge}
      true -> :ok
    end
  end

  defp ticket_user("login", _ticket), do: {:ok, nil}
  defp ticket_user(mode, ticket) when mode in ["link", "delete"], do: Auth.verify_oauth_ticket(ticket, mode)
  defp ticket_user(_mode, _ticket), do: {:error, :unknown_mode}

  defp start_url("link", user_id, provider, challenge),
    do: Auth.link_url(%Udo.Accounts.User{id: user_id}, provider, callback_url(), challenge)

  defp start_url(_login_or_delete, _user_id, provider, challenge),
    do: Auth.authorize_url(provider, callback_url(), challenge)

  defp callback_url, do: UdoWeb.Endpoint.url() <> "/auth/oauth/callback"

  defp with_param(path, key, value) do
    uri = URI.parse(path)
    query = (uri.query || "") |> URI.decode_query() |> Map.put(key, value) |> URI.encode_query()
    URI.to_string(%{uri | query: query})
  end

  # Where a login lands: restaurant owners (anyone with a brand, approved or not) on /merchant,
  # everyone else on the home page.
  defp home_for(user), do: if(Udo.Brands.owned_brand(user), do: ~p"/merchant", else: ~p"/")

  @doc """
  A `return_to` that stays on this site, or nil: starts with "/", not "//" or "/\\" (browsers
  read both as another site), no control characters, and no host or scheme once parsed.
  """
  def safe_return_to("/" <> _ = path) do
    cond do
      String.starts_with?(path, ["//", "/\\"]) -> nil
      String.match?(path, ~r/[[:cntrl:]]/) -> nil
      match?(%URI{host: nil, scheme: nil}, URI.parse(path)) -> path
      true -> nil
    end
  end

  def safe_return_to(_path), do: nil
end
