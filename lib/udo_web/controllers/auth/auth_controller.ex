defmodule UdoWeb.AuthController do
  use UdoWeb, :controller

  def send_otp(conn, %{"mode" => mode_str, "identifier" => identifier}) do
    with {:ok, mode} <- parse_mode(mode_str),
         {:ok, :sent} <- Udo.Auth.send_otp(mode, identifier) do
      json(conn, %{success: true})
    else
      {:error, :invalid_mode} ->
        conn |> put_status(:bad_request) |> json(%{success: false, message: "Invalid auth mode."})

      {:error, :rate_limited} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Rate limited."})

      {:error, _reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Could not send code."})
    end
  end

  def verify_otp(conn, %{"mode" => mode_str, "identifier" => identifier, "code" => code}) do
    with {:ok, mode} <- parse_mode(mode_str),
         {:ok, login_token} <- Udo.Auth.verify_otp(mode, identifier, code),
         {:ok, user} <- Udo.Auth.exchange_login_token(login_token) do
      json(conn, %{
        success: true,
        session_token: Udo.Auth.generate_session_token(user),
        user_id: user.id
      })
    else
      {:error, :invalid_mode} ->
        conn |> put_status(:bad_request) |> json(%{success: false, message: "Invalid auth mode."})

      {:error, :rate_limited} ->
        conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Too many attempts."})

      {:error, :expired} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Code expired."})

      {:error, _reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid code."})
    end
  end

  defp parse_mode("phone"), do: {:ok, :phone}
  defp parse_mode("email"), do: {:ok, :email}
  defp parse_mode(_), do: {:error, :invalid_mode}
end






# defmodule UdoWeb.AuthController do
#   use UdoWeb, :controller


#   def send_otp(conn, %{"mode" => mode, "identifier" => identifier}) do
#     mode = String.to_existing_atom(mode)

#     case Udo.Auth.send_otp(mode, identifier) do
#       {:ok, :sent} ->
#         json(conn, %{success: true})

#       {:error, :rate_limited} ->
#         conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Rate limited."})

#       {:error, _reason} ->
#         conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Could not send code."})
#     end
#   end


#   def verify_otp(conn, %{"mode" => mode, "identifier" => identifier, "code" => code}) do
#     mode = String.to_existing_atom(mode)

#     with {:ok, login_token} <- Udo.Auth.verify_otp(mode, identifier, code),
#          {:ok, user} <- Udo.Auth.exchange_login_token(login_token) do
#       # Mobile gets the session token directly in the response body —
#       # there's no cookie/redirect dance needed since there's no browser
#       # to hand a Set-Cookie header to.
#       json(conn, %{success: true, session_token: Udo.Auth.generate_session_token(user), user_id: user.id})
#     else
#       {:error, :rate_limited} ->
#         conn |> put_status(:too_many_requests) |> json(%{success: false, message: "Too many attempts."})

#       {:error, :expired} ->
#         conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Code expired."})

#       {:error, _reason} ->
#         conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Invalid code."})
#     end
#   end




#   # def verify_phone_otp(conn, %{"phone" => phone, "otp" => otp_token}) do
#   #   case Udo2.Auth.SupabaseClient.verify_otp(phone, otp_token) do
#   #     {:ok, %{access_token: token, user: user}} ->
#   #       # For mobile apps: return JSON response with token
#   #       if get_format(conn) == "json" do
#   #         json(conn, %{success: true, token: token, user: user})
#   #       else
#   #         # For web: log them in via session and redirect
#   #         conn
#   #         |> put_session(:user_token, token)
#   #         |> configure_session(renew: true)
#   #         |> redirect(to: ~p"/")
#   #       end

#   #     {:error, reason} ->
#   #       if get_format(conn) == "json" do
#   #         conn |> put_status(:unauthorized) |> json(%{success: false, error: reason})
#   #       else
#   #         conn
#   #         |> put_flash(:error, reason)
#   #         |> redirect(to: ~p"/login")
#   #       end
#   #   end
#   # end
# end
