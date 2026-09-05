defmodule UdoWeb.Plugs.ApiAuth do
  import Plug.Conn
  alias Udo.Accounts

  def init(opts), do: opts

  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
        %Udo.Accounts.User{} = user <- Accounts.get_user_by_session_token(token) do
      assign(conn, :current_user, user)
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> Phoenix.Controller.json(%{success: false, message: "Not authenticated."})
        |> halt()
    end
  end
end
