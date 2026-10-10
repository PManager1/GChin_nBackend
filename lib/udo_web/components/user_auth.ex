defmodule UdoWeb.UserAuth do
  @moduledoc """
  Puts the signed-in user on LiveView sockets. Web login and logout live in
  UdoWeb.SessionController (POST/DELETE /session).
  """

  def on_mount(:mount_current_user, _params, session, socket) do
    current_user =
      case session["user_token"] do
        nil -> nil
        token -> Udo.Auth.get_user_by_session_token(token)
      end

    {:cont, Phoenix.Component.assign(socket, :current_user, current_user)}
  end
end
