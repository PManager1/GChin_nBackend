defmodule UdoWeb.Api.AuthControllerM do
  use UdoWeb, :controller

  def send_otp(conn, %{"mode" => mode, "identifier" => identifier}) when mode in ["phone", "email"] do

    case Udo.Auth.send_otp(mode, identifier) do
      {:ok, :sent} ->
        json(conn, %{success: true})

      {:error, :rate_limited} ->
        conn
        |> put_status(:too_many_requests)
        |> json(%{success: false, message: "Please wait before requesting another code."})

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



  def verify_otp(conn, %{"mode" => mode, "identifier" => identifier, "code" => code}) do
    mode = String.to_existing_atom(mode)

    with {:ok, login_token} <- Udo.Auth.verify_otp(mode, identifier, code),
         {:ok, user} <- Udo.Auth.exchange_login_token(login_token) do
      # session_token = Udo.Accounts.generate_user_session_token(user, "mobile")
      session_token = Udo.Accounts.generate_user_session_token(user)
      json(conn, %{success: true, session_token: session_token, user_id: user.id})
    else
      {:error, :rate_limited} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Too many attempts."})

      {:error, :expired} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Code expired."})

      {:error, reason} when is_binary(reason) ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: reason})

      {:error, _reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid code."})
    end
  end



  def logout(conn, _params) do
    token = conn |> get_req_header("authorization") |> List.first()
    case token do
      "Bearer " <> t -> delete_session_token(t)
      _ -> :ok
    end

    if user = conn.assigns[:current_user] do
      # Close this user's live chat sockets (UdoWeb.UserSocket.id/1).
      UdoWeb.Endpoint.broadcast("user_socket:#{user.id}", "disconnect", %{})
      # A logged-out worker is offline: no more offers.
      Udo.Orders.set_online(user.id, false)
    end

    json(conn, %{success: true})
  end

  def delete_session_token(token) do
    # Finds the token in your database and deletes it
    case Udo.Repo.get_by(Udo.Accounts.UserToken, token: token) do
      %Udo.Accounts.UserToken{} = user_token -> Udo.Repo.delete(user_token)
      nil -> {:error, :not_found}
    end
  end



end
