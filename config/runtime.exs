import Config

# In dev, load udo3/.env so CLOUDFLARE_* etc. don't have to be exported by hand.
# Variables already set in the shell win over the file.
if config_env() == :dev and File.exists?(".env") do
  ".env"
  |> File.read!()
  |> String.split("\n")
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
  |> Enum.each(fn line ->
    case String.split(line, "=", parts: 2) do
      [key, value] ->
        key = String.trim(key)
        value = value |> String.trim() |> String.trim("\"") |> String.trim("'")
        if System.get_env(key) == nil, do: System.put_env(key, value)

      _ ->
        :ok
    end
  end)
end

# Picking/payment sweeper (Udo.Picking.Sweeper): on in production, off in dev
# (it would act on the shared Supabase data). SWEEPER_ENABLED=true turns it on
# locally to test it. Tests call sweep/1 directly.
if config_env() != :test do
  default = if config_env() == :prod, do: "true", else: "false"
  config :udo, :sweeper, System.get_env("SWEEPER_ENABLED", default) == "true"
end

# Replacements (shopper proposes a substitute, customer approves). On unless REPLACEMENTS_ENABLED=false.
config :udo, :replacements_enabled, System.get_env("REPLACEMENTS_ENABLED", "true") != "false"

# Stripe (Udo.Payments). Dev: udo3/.env. Prod: gigalixir config:set STRIPE_SECRET_KEY=sk_test_…
# Only test keys until go-live: the app refuses to start with a live key unless
# PAYMENTS_LIVE=true (Udo.Payments.Guard).
if config_env() != :test do
  config :udo, :stripe,
    secret_key: System.get_env("STRIPE_SECRET_KEY"),
    publishable_key: System.get_env("STRIPE_PUBLISHABLE_KEY"),
    webhook_secret: System.get_env("STRIPE_WEBHOOK_SECRET")
end

# Tax always comes from Stripe Tax (Udo.Payments.calculate_tax/3); there is no fallback rate.
# Tax codes (Stripe's txcd_…): an unset one uses the Stripe account's default code.
config :udo, :tax_codes, %{
  grocery: System.get_env("TAX_CODE_GROCERY"),
  restaurant: System.get_env("TAX_CODE_RESTAURANT"),
  service_fee: System.get_env("TAX_CODE_SERVICE_FEE"),
  delivery: System.get_env("TAX_CODE_DELIVERY")
}

# SMS OTP delivery (Udo.Auth.SnsClient via the Supabase "Send SMS" hook, /api/v1/auth/sms-hook).
# Dev: udo3/.env. Prod: gigalixir config:set SUPABASE_SMS_HOOK_SECRET=v1,whsec_… AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=…
# The AWS key needs sns:Publish.
if config_env() != :test do
  config :udo, :sms,
    hook_secret: System.get_env("SUPABASE_SMS_HOOK_SECRET"),
    aws_access_key_id: System.get_env("AWS_ACCESS_KEY_ID"),
    aws_secret_access_key: System.get_env("AWS_SECRET_ACCESS_KEY"),
    origination_number: System.get_env("SNS_ORIGINATION_NUMBER", "+12704861230")

  # Key for hashing phone/email/IP in the SMS rate limits (Udo.Auth). Unset: falls back to
  # SECRET_KEY_BASE. Prod: gigalixir config:set OTP_HASH_SECRET=$(mix phx.gen.secret)
  config :udo, :otp_hash_secret, System.get_env("OTP_HASH_SECRET")
end

# Google + Apple sign-in. Server-only secrets; never sent to an app or logged.
# Prod: gigalixir config:set SUPABASE_SERVICE_ROLE_KEY=… APPLE_TEAM_ID=…
#   APPLE_KEY_ID=… APPLE_SERVICES_ID=… APPLE_PRIVATE_KEY="$(cat AuthKey_XXXX.p8)"
# The buttons' on/off switch is on /admin (Udo.Auth.social_enabled?/0).
if config_env() != :test do
  config :udo, :social_auth,
    service_role_key: System.get_env("SUPABASE_SERVICE_ROLE_KEY")

  # Sign in with Apple key (.p8), used to revoke Apple access when an account is deleted.
  config :udo, :apple,
    team_id: System.get_env("APPLE_TEAM_ID"),
    key_id: System.get_env("APPLE_KEY_ID"),
    private_key: (System.get_env("APPLE_PRIVATE_KEY") || "") |> String.replace("\\n", "\n"),
    services_id: System.get_env("APPLE_SERVICES_ID"),
    bundle_ids: System.get_env("APPLE_BUNDLE_IDS", "com.udonowapp.app,com.udopro.udopro") |> String.split(",", trim: true)
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/udo start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :udo, UdoWeb.Endpoint, server: true
end

config :udo, UdoWeb.Endpoint, http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# Mapbox public (pk.) token for the delivery path map on /orders/:id. Restrict it to
# your domains in the Mapbox dashboard. Without it the map shows a "not configured" note.
config :udo, :mapbox_public_token, System.get_env("MAPBOX_PUBLIC_TOKEN")

# Google Places / Geocoding key. Dev: udo3/.env. Prod: gigalixir config:set GOOGLE_MAPS_API_KEY=...
# Without it, address search returns nothing and address saves/orders fail closed.
google_maps_api_key =
  System.get_env("GOOGLE_MAPS_API_KEY") || System.get_env("GOOGLE_PLACES_API_KEY")

# Tests set a dummy key in config/test.exs and stub Google.
if config_env() != :test do
  if is_nil(google_maps_api_key) do
    IO.warn("GOOGLE_MAPS_API_KEY is not set: address search and the service-area check will fail")
  end

  config :udo, :google_maps_api_key, google_maps_api_key
  config :udo, :google_places, api_key: google_maps_api_key
end

# Browser key for the admin maps (Maps JavaScript API only, locked to our sites in
# Google Cloud). Never the server key above: anything sent to a browser is public.
# Without it the admin maps are hidden. Prod: gigalixir config:set GOOGLE_MAPS_BROWSER_KEY=...
# Dev only: falls back to the server key so the maps work on localhost before the
# browser key exists. Prod never does (the server key must not reach browsers).
browser_key = System.get_env("GOOGLE_MAPS_BROWSER_KEY")

if config_env() == :dev,
  do: config(:udo, :google_maps_browser_key, browser_key || google_maps_api_key)

if config_env() == :prod, do: config(:udo, :google_maps_browser_key, browser_key)

# Google Analytics tag in root.html.heex. Prod only, so local runs and tests don't
# add fake visits. Not a secret: the ID is visible in every page's HTML.
if config_env() == :prod, do: config(:udo, :google_analytics_id, "G-CYBTY44N3D")

# Client keys served to the apps by GET /api/v1/appconfig. Client-safe values only.
# Google: one key per platform, restricted in Google Cloud to the app bundle/package ids
# (never the server key above). Blank = the apps keep their cached or baked-in keys.
config :udo, :app_config,
  google_maps_key_ios: System.get_env("GOOGLE_MAPS_IOS_KEY"),
  google_maps_key_android: System.get_env("GOOGLE_MAPS_ANDROID_KEY"),
  cloudinary_cloud: System.get_env("CLOUDINARY_CLOUD"),
  cloudinary_upload_preset: System.get_env("CLOUDINARY_UPLOAD_PRESET"),
  # "Open App" button on mobile web. No store URL set = no button.
  ios_app_store_url: System.get_env("IOS_APP_STORE_URL"),
  android_play_store_url: System.get_env("ANDROID_PLAY_STORE_URL"),
  # Team ID + bundle ID of the iOS app (IC), for apple-app-site-association.
  ios_app_id: System.get_env("IOS_APP_ID", "JKVA9YA8X3.com.udonowapp.app"),
  android_package: System.get_env("ANDROID_PACKAGE"),
  android_sha256: System.get_env("ANDROID_CERT_SHA256")

# Image uploads (Udo.Upload.UploadImage) go to this R2 bucket.
# Tests set a dummy bucket in config/test.exs and stub Cloudflare.
if config_env() != :test do
  config :udo, :cloudflare_r2,
    account_id: System.get_env("CLOUDFLARE_ACCOUNT_ID"),
    api_token: System.get_env("CLOUDFLARE_API_TOKEN"),
    bucket: System.get_env("CLOUDFLARE_R2_BUCKET"),
    public_url: System.get_env("CLOUDFLARE_R2_PUBLIC_URL")
end

# Voice messages (Udo.Messages): VOICE_MESSAGES_ENABLED=false turns them off (the apps hide the mic).
# The files go to a separate R2 bucket with public access OFF; the same API token must reach it.
# Limits and retention are in config.exs.
if config_env() != :test do
  config :udo, :voice_messages,
    enabled: System.get_env("VOICE_MESSAGES_ENABLED", "false") == "true",
    bucket: System.get_env("CLOUDFLARE_R2_VOICE_BUCKET")
end

# Delivery photos (Udo.Upload.UploadImage): a separate R2 bucket with public access OFF, so
# only the order's customer, driver and admins can open them (10-minute signed links). The
# same API token must reach it. Not set = delivery photos stay public as before.
if config_env() != :test do
  config :udo, :delivery_photos, bucket: System.get_env("CLOUDFLARE_R2_DELIVERY_BUCKET")
end

# Push notifications (Udo.Push). Each side is only started when its keys are set.
# Keys can be given inline (APNS_KEY with "\n" for newlines, FCM_SERVICE_ACCOUNT_JSON on one line)
# or as file paths (APNS_KEY_PATH, FCM_SERVICE_ACCOUNT_PATH).
read_secret = fn inline_var, path_var ->
  cond do
    path = System.get_env(path_var) -> File.read!(path)
    value = System.get_env(inline_var) -> String.replace(value, "\\n", "\n")
    true -> nil
  end
end

if apns_key = read_secret.("APNS_KEY", "APNS_KEY_PATH") do
  config :udo, Udo.Push.APNS,
    adapter: Pigeon.APNS,
    key: apns_key,
    key_identifier: System.fetch_env!("APNS_KEY_ID"),
    team_id: System.fetch_env!("APNS_TEAM_ID"),
    # "dev" for Xcode builds, "prod" for TestFlight / App Store builds
    mode: if(System.get_env("APNS_MODE", "prod") == "dev", do: :dev, else: :prod)
end

if fcm_json = read_secret.("FCM_SERVICE_ACCOUNT_JSON", "FCM_SERVICE_ACCOUNT_PATH") do
  credentials = Jason.decode!(fcm_json)
  config :udo, :fcm_service_account, credentials

  config :udo, Udo.Push.FCM,
    adapter: Pigeon.FCM,
    auth: Udo.Goth,
    project_id: System.get_env("FCM_PROJECT_ID", credentials["project_id"])
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :udo, UdoWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/udo_web/router\.ex$"E,
        ~r"lib/udo_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :udo, Udo.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "3"),
    # <-- THIS PREVENTS PREPARED STATEMENT ERRORS PERMANENTLY
    prepare: :unnamed,

    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "bigshiftco.com"

  config :udo, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :udo, UdoWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :udo, UdoWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :udo, UdoWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # Mailer: contact messages go out through Gmail (Udo.Mailer.notify_admin/4).
  # The Gmail address (username) is set on /admin/sitesettings and passed at send time.
  # GMAIL_APP_PASSWORD is a Google "App Password" for that Gmail. Only in env, never in the DB.
  # Missing: the app still boots and notify_admin returns :error.
  config :udo, Udo.Mailer,
    adapter: Swoosh.Adapters.SMTP,
    relay: "smtp.gmail.com",
    port: 587,
    ssl: false,
    tls: :always,
    auth: :always,
    # Google shows App Passwords as "abcd efgh ijkl mnop": spaces are dropped.
    password: String.replace(System.get_env("GMAIL_APP_PASSWORD") || "", ~r/\s/, ""),
    retries: 1,
    tls_options: [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: ~c"smtp.gmail.com",
      depth: 99,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
end
