defmodule UdoWeb.Api.ProfileJSON do
  def show(%{user: user, profile: profile}) do
    %{
      success: true,
      data: %{
        id: user.id,
        email: user.email,
        phone: user.phone,
        first_name: profile.first_name || "",
        last_name: profile.last_name || "",
        phone_number: user.phone || Map.get(user, :phone_number) || "",
        profile_image_url: profile.profile_image_url || "",
        # Tester role: the worker apps show the test tools (mock orders, after-Accept options).
        is_tester: Udo.Admin.AdminUsers.tester?(user)
      }
    }
  end

  def image_updated(%{profile_image_url: url}) do
    %{
      success: true,
      data: %{profile_image_url: url}
    }
  end

  def error(%{message: message}) do
    %{
      success: false,
      message: message
    }
  end
end


# defmodule UdoWeb.Api.ProfileJSON do
#   def show(%{profile_data: data}) do
#     %{success: true, data: data}
#   end
# end
