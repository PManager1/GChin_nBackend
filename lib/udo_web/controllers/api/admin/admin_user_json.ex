defmodule UdoWeb.Admin.AdminUserJSON do
  alias Udo.Admin.AdminProfile

  @doc """
  Renders a list of admin user profiles.
  """
  def index(%{profiles: profiles}) do
    %{data: Enum.map(profiles, &data/1)}
  end

  @doc """
  Renders a single admin user profile.
  """
  def show(%{profile: profile}) do
    %{data: data(profile)}
  end

  # Private helper to map the 50+ fields into a clean JSON structure
  defp data(%AdminProfile{} = profile) do
    %{
      id: profile.id,
      supabase_id: profile.supabase_id,
      email: profile.email,
      first_name: profile.first_name,
      last_name: profile.last_name,
      name: profile.name,
      date_of_birth: profile.date_of_birth,
      gender: profile.gender,
      home_address: profile.home_address,
      role: profile.role,
      roles: profile.roles,
      is_provider: profile.is_provider,
      service_profile_id: profile.service_profile_id,
      subscription: profile.subscription,
      is_verified: profile.is_verified,
      account_status: profile.account_status,
      referral_code: profile.referral_code,
      referred_by: profile.referred_by,
      auth_provider: profile.auth_provider,
      customer_rating: profile.customer_rating,
      customer_reviews_count: profile.customer_reviews_count,
      stripe_customer_id: profile.stripe_customer_id,
      stripe_connected_acct_id: profile.stripe_connected_acct_id,
      picture: profile.picture,
      profile_image_url: profile.profile_image_url,
      currency: profile.currency,
      time_zone: profile.time_zone,
      language: profile.language,
      # JSONB Maps
      rider_profile: profile.rider_profile,
      preferences: profile.preferences,
      provider_selected_services: profile.provider_selected_services,
      client_selected_services: profile.client_selected_services,
      verification_photos: profile.verification_photos,
      current_location: profile.current_location,
      notifications: profile.notifications,
      privacy: profile.privacy,
      created_at: profile.created_at,
      updated_at: profile.updated_at
    }
  end
end
