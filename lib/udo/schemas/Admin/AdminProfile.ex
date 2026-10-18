defmodule Udo.Admin.AdminProfile do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "profiles" do
    # Identifiers & Basic Info
    field :supabase_id, :string
    field :email, :string
    field :password_hash, :string
    field :first_name, :string
    field :last_name, :string
    field :name, :string
    field :date_of_birth, :string
    field :gender, :string
    field :home_address, :string

    # Roles & Access
    field :role, :string, default: "Rider"
    field :roles, {:array, :string}
    field :is_provider, :boolean, default: false
    # Worker "Online" switch (IP/AP): offer pushes go only to online workers.
    field :is_online, :boolean, default: false
    field :online_at, :utc_datetime
    field :service_profile_id, :binary_id
    field :subscription, :string
    field :is_verified, :boolean, default: false
    field :account_status, :string

    # Referrals & Auth
    field :referral_code, :string
    field :referred_by, :string
    field :auth_provider, :string
    field :google_id, :string
    field :google_access_token, :string
    field :google_refresh_token, :string
    field :google_token_expires, :utc_datetime

    # Push Notification Tokens
    field :expo_push_token, :string
    field :ios_device_token, :string
    field :fcm_device_token, :string

    # Ratings & Payments
    field :customer_rating, :float, default: 5.0
    field :customer_reviews_count, :integer, default: 0
    field :stripe_customer_id, :string
    field :stripe_connected_acct_id, :string

    # Images & Preferences
    field :picture, :string
    field :profile_image, :string
    field :profile_image_url, :string
    field :currency, :string, default: "usd"
    field :time_zone, :string, default: "est"
    field :language, :string, default: "en"

    # JSONB Flexible Objects
    field :rider_profile, :map
    field :preferences, :map
    field :provider_selected_services, :map
    field :client_selected_services, :map
    field :saved_payment_method, :map
    field :saved_bank_account, :map
    field :recent_searches, :map
    field :recently_visited_brands, :map
    # ID photos (front/left/right) and the worker's selfie list (Udo.Orders.Selfie). Not loaded by
    # default, so everyday profile loads stay small: Udo.Admin.AdminUsers asks for it.
    field :verification_photos, :map, load_in_query: false
    field :current_location, :map
    field :notifications, :map
    field :privacy, :map

    timestamps(type: :utc_datetime, inserted_at: :created_at, updated_at: :updated_at)
  end
end
