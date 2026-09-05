defmodule UdoWeb.Api.ProfileController do
  use UdoWeb, :controller
  alias Udo.Accounts

  def show(conn, _params) do
    user = Udo.Accounts.get_user_with_profile(conn.assigns.current_user.id)

    json(conn, %{
      success: true,
      data: %{
        id: user.id,
        email: user.email,
        phone: user.phone,
        inserted_at: user.inserted_at,
        profile_image_url: user.profile && user.profile.profile_image_url
      }
    })
  end

  def update_profile_image(conn, %{"profile_image_url" => url}) do
    user_id = conn.assigns.current_user.id

    case Udo.Accounts.upsert_profile_image(user_id, url) do
      {:ok, profile} ->
        json(conn, %{success: true, data: %{profile_image_url: profile.profile_image_url}})
      {:error, _changeset} ->
        conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Could not update profile image."})
    end
  end


  # Accounts context
  # def update_profile_image(user, attrs) do
  #   user
  #   |> User.profile_image_changeset(attrs)
  #   |> Repo.update()
  # end

  def update_profile_image(user, attrs) do
    %Udo.Accounts.Profile{}
    |> Udo.Accounts.Profile.changeset(Map.put(attrs, :user_id, user.id))
    |> Repo.insert(on_conflict: {:replace, [:profile_image_url]}, conflict_target: :user_id)
  end

end


#  NOT SURE
# JUST TESTIGNG IT
