defmodule UdoWeb.Api.ProfileController do
  use UdoWeb, :controller
  alias Udo.Accounts

  def show(conn, _params) do
    user = conn.assigns.current_user

    conn
    |> put_status(:ok)
    |> json(%{
      success: true,
      data: %{
        id: user.id,
        email: user.email,
        phone: user.phone,
        inserted_at: user.inserted_at
      }
    })
  end
end


#  NOT SURE
# JUST TESTIGNG IT
