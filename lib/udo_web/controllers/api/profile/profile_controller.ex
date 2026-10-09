defmodule UdoWeb.Api.ProfileController do
  use UdoWeb, :controller

  def show(conn, _params) do
    user = Udo.Accounts.get_user_with_profile(conn.assigns.current_user.id)
    profile = user.profile || %Udo.Accounts.Profile{}

    render(conn, :show, user: user, profile: profile)
  end

  def update(conn, params) do
    user = conn.assigns.current_user
    user_id = user.id

    # Only profile fields. Phone/email are never changed here (they need a verified code).
    profile_attrs =
      params
      |> Map.take(["first_name", "last_name", "profile_image_url"])
      |> Map.reject(fn {_, v} -> is_nil(v) or (is_binary(v) and String.trim(v) == "") end)

    if profile_attrs != %{} do
      Udo.Accounts.upsert_profile(user_id, profile_attrs)
    end

    user = Udo.Accounts.get_user_with_profile(user_id)
    profile = user.profile || %Udo.Accounts.Profile{}

    render(conn, :show, user: user, profile: profile)
  end


  def update_profile_image(conn, %{"profile_image_url" => url}) do
  user_id = conn.assigns.current_user.id

  case Udo.Accounts.upsert_profile_image(user_id, url) do
    {:ok, profile} ->
      render(conn, :image_updated, profile_image_url: profile.profile_image_url)

    {:error, _changeset} ->
      conn
      |> put_status(:unprocessable_entity)
      |> render(:error, message: "Could not update profile image.")
  end
end



end



# defmodule UdoWeb.Api.ProfileController do
#   use UdoWeb, :controller
#   alias Udo.Accounts

#   def show(conn, _params) do
#     user = Udo.Accounts.get_user_with_profile(conn.assigns.current_user.id)
#     # profile = user.profile || %{}
#     profile = user.profile || %Udo.Accounts.Profile{}

#     json(conn, %{
#       success: true,
#       data: %{
#         id: user.id,
#         email: user.email,
#         phone: user.phone,
#         inserted_at: user.inserted_at,
#         first_name: profile.first_name || "",
#         last_name: profile.last_name || "",
#         # phone_number: profile.phone_number || "",
#         phone_number: user.phone || Map.get(user, :phone_number) || "",
#         profile_image_url: profile.profile_image_url || ""
#       }
#     })
#   end

#   def update(conn, params) do
#     user = conn.assigns.current_user
#     user_id = user.id

#     _ = Udo.Accounts.update_user(user, params)

#     profile_attrs =
#       params
#       |> Map.take(["first_name", "last_name", "profile_image_url"])
#       |> Map.reject(fn {_, v} -> is_nil(v) or (is_binary(v) and String.trim(v) == "") end)

#     profile =
#       if profile_attrs != %{} do
#         {:ok, p} = Udo.Accounts.upsert_profile(user_id, profile_attrs)
#         p
#       else
#         Udo.Accounts.get_user_with_profile(user_id)
#         |> Map.get(:profile, %Udo.Accounts.Profile{})
#       end

#     user = Udo.Accounts.get_user_with_profile(user_id)

#     json(conn, %{
#       success: true,
#       data: %{
#         id: user.id,
#         email: user.email,
#         phone: user.phone,
#         first_name: profile.first_name || "",
#         last_name: profile.last_name || "",
#         # phone_number: profile.phone_number || "",
#         phone_number: user.phone || Map.get(user, :phone_number) || "",
#         profile_image_url: profile.profile_image_url || ""
#       }
#     })
#   end

#   def update_profile_image(conn, %{"profile_image_url" => url}) do
#     user_id = conn.assigns.current_user.id

#     case Udo.Accounts.upsert_profile_image(user_id, url) do
#       {:ok, profile} ->
#         json(conn, %{success: true, data: %{profile_image_url: profile.profile_image_url}})
#       {:error, _changeset} ->
#         conn |> put_status(:unprocessable_entity) |> json(%{success: false, message: "Could not update profile image."})
#     end
#   end


#   # Accounts context
#   # def update_profile_image(user, attrs) do
#   #   user
#   #   |> User.profile_image_changeset(attrs)
#   #   |> Repo.update()
#   # end

#   def update_profile_image(user, attrs) do
#     %Udo.Accounts.Profile{}
#     |> Udo.Accounts.Profile.changeset(Map.put(attrs, :user_id, user.id))
#     |> Repo.insert(on_conflict: {:replace, [:profile_image_url]}, conflict_target: :user_id)
#   end

# end


# #  NOT SURE
# # JUST TESTIGNG IT
