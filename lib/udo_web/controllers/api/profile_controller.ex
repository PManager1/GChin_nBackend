defmodule UdoWeb.Api.ProfileController do
  use UdoWeb, :controller
  alias Udo.Accounts

  def show(conn, _params) do
    # Assuming your auth plug assigns current_user or user_id to conn.assigns
    user_id = conn.assigns.current_user_id # or conn.assigns.current_user.id

    case Accounts.get_user_profile(user_id) do
      {:ok, user} ->
        conn
        |> put_status(:ok)
        |> json(%{
          success: true,
          data: %{
            id: user.id,
            email: user.email,
            phone: user.phone,
            inserted_at: user.inserted_at
            # Add other profile fields here as needed
          }
        })

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{success: false, error: "User profile not found"})
    end
  end
end


#  NOT SURE
# JUST TESTIGNG IT
