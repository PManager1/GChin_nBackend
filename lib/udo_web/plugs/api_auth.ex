defmodule UdoWeb.Plugs.ApiAuth do
  @moduledoc """
  Bearer-token auth for the JSON API. `plug UdoWeb.Plugs.ApiAuth, admin: true`
  also requires an admin (Udo.Admin.AdminUsers.admin?/1): 401 without a valid
  token, 403 for a signed-in user who isn't an admin.
  """
  import Plug.Conn
  alias Udo.Accounts

  # `plug UdoWeb.Plugs.ApiAuth, admin: true` also requires an admin (403 otherwise).
  def init(opts), do: opts

  def call(conn, opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
        %Udo.Accounts.User{} = user <- Accounts.get_user_by_session_token(token) do
      conn
      |> assign(:current_user, user)
      |> assign(:session_token, token)
      |> require_admin(opts[:admin])
      |> require_admin(opts[:admin], user)
    else
      _ -> deny(conn, :unauthorized, "Not authenticated.")
    end
  end

  defp require_admin(conn, true) do
    if Udo.Admin.AdminUsers.admin?(conn.assigns.current_user),
      do: conn,
      else: deny(conn, :forbidden, "Admins only.")
  end

  defp require_admin(conn, _), do: conn

  defp deny(conn, status, message) do
    conn
    |> put_status(status)
    |> Phoenix.Controller.json(%{success: false, message: message})
    |> halt()
  end

  defp require_admin(conn, true, user) do
    if Udo.Admin.AdminUsers.admin?(user) do
      conn
    else
      conn
      |> put_status(:forbidden)
      |> Phoenix.Controller.json(%{error: "Admins only"})
      |> halt()
    end
  end

  defp require_admin(conn, _, _user), do: conn
end
