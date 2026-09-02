defmodule UdoWeb.SessionController do
  use UdoWeb, :controller

  def create(conn, %{"login_token" => login_token}) do
    case Udo.Auth.exchange_login_token(login_token) do
      {:ok, user} ->
        conn
        |> put_session(:user_token, Udo.Auth.generate_session_token(user))
        |> configure_session(renew: true)
        |> redirect(to: ~p"/")

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Login session expired, please try again.")
        |> redirect(to: ~p"/")
    end
  end

  def delete(conn, _params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: ~p"/")
  end
end
