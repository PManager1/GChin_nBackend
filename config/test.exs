import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :udo, Udo.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "udo_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :udo, UdoWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "g9RiXivd1gwgS4KWzWCUECF+x8yjnidl927HTsWtZGykdKIPAJxc7YdxzBcbyrU3",
  server: false

# In test we don't send emails
config :udo, Udo.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Google Places/Geocoding is stubbed in tests (see Udo.Geocoding)
config :udo, :geocoding_req_options, plug: {Req.Test, Udo.Geocoding}, retry: false

# The brand API (store pages) is stubbed in tests too (see Udo.BrandSearchAPI)
config :udo, :brand_api_req_options, plug: {Req.Test, Udo.BrandSearchAPI}, retry: false
config :udo, :google_maps_api_key, "test-key"
config :udo, :google_places, api_key: "test-key"
config :udo, :google_maps_browser_key, "browser-test-key"

# Payments: tests set expectations on the mock (stubbed with LogAdapter by default);
# the Stripe adapter's HTTP is stubbed with Req.Test.
config :udo, :payments_adapter, Udo.PaymentsMock
# Login codes: 1 a minute on prod (Udo.Auth); off here so the hourly tests can send in a row.
config :udo, :otp_per_minute, 100
config :udo, :stripe_req_options, plug: {Req.Test, Udo.Payments.Stripe}, retry: false
config :udo, :stripe, secret_key: "sk_test_fake", publishable_key: "pk_test_fake", webhook_secret: "whsec_test"
config :udo, :sweeper, false
# Udo.SiteVariables: no minute-by-minute reload (no DB sandbox for it); update/1 fills the copy.
config :udo, :site_variables_refresh, false
# Tax counters are written in the background, outside the test's database sandbox.
config :udo, :count_tax_events, false
# Payout alerts (Udo.Payments.Payouts.alert/3) are logged in tests; the email/text is skipped.
config :udo, :payout_alerts, false

# SMS (Udo.Auth.SnsClient / Supabase SMS hook): AWS SNS is stubbed with Req.Test.
config :udo, :sns_req_options, plug: {Req.Test, Udo.Auth.SnsClient}, retry: false
# Supabase Auth (Udo.Auth.SupabaseClient) is stubbed the same way.
config :udo, :supabase_req_options, plug: {Req.Test, Udo.Auth.SupabaseClient}, retry: false
config :udo, :social_auth, service_role_key: "service-role-test"
# Apple's token/revoke endpoints (account deletion).
config :udo, :apple_req_options, plug: {Req.Test, Udo.Auth.Apple}, retry: false

config :udo, :sms,
  hook_secret: "v1,whsec_" <> Base.encode64("test-hook-secret"),
  aws_access_key_id: "AKIATEST",
  aws_secret_access_key: "test-secret",
  origination_number: "+12704861230"

# Cloudflare R2 is stubbed in tests (see Udo.Upload.UploadImage)
config :udo, :r2_req_options, plug: {Req.Test, Udo.Upload.UploadImage}, retry: false

config :udo, :cloudflare_r2,
  account_id: "test-account",
  api_token: "test-token",
  bucket: "test-bucket",
  public_url: "https://r2.test"

# Voice messages on, into a stubbed bucket (limits come from config.exs).
config :udo, :voice_messages, enabled: true, bucket: "test-voice"

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
