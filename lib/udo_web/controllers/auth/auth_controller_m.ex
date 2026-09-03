defmodule UdoWeb.Api.AuthControllerM do
  use UdoWeb, :controller

  def send_otp(conn, %{"mode" => mode, "identifier" => identifier}) do
    mode = String.to_existing_atom(mode)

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

  def verify_otp(conn, %{"mode" => mode, "identifier" => identifier, "code" => code}) do
    mode = String.to_existing_atom(mode)

    with {:ok, login_token} <- Udo.Auth.verify_otp(mode, identifier, code),
         {:ok, user} <- Udo.Auth.exchange_login_token(login_token) do
      session_token = Udo.Accounts.generate_user_session_token(user, "mobile")
      json(conn, %{success: true, session_token: session_token, user_id: user.id})
    else
      {:error, :rate_limited} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Too many attempts."})

      {:error, :expired} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Code expired."})

      {:error, _reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid code."})
    end
  end
end
