# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config


config :udo, :scopes,
  user: [
    default: true,
    module: Udo.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users
  ]

# Real time zones (America/New_York) for DateTime.shift_zone!/2. /a/calls shows times in ET.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

config :udo,
  ecto_repos: [Udo.Repo],
  generators: [timestamp_type: :utc_datetime]

# The live site's address for anything printed (driver card QR codes). The same in every
# environment, so a card made on localhost or staging still points at the real site.
config :udo, :public_url, "https://bigshiftco.com"

# Configure the endpoint
config :udo, UdoWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: UdoWeb.ErrorHTML, json: UdoWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Udo.PubSub,
  live_view: [signing_salt: "5zezlB2j"]


# Google + Apple sign-in (Udo.Auth). The on/off switch is on /admin.
# app_schemes: the deep link each app gets back after the browser login (IP already owns u-do://).
config :udo, :social_auth,
  app_schemes: %{"ic" => "birdyic", "ip" => "u-do", "ac" => "birdyac", "ap" => "birdyap"}

# ---- Customer-facing settings (not secrets) ----
# Edit here, commit, push. No env var needed. Hidden from customers while it says CHANGE-ME.
config :udo, :support_email, "support@CHANGE-ME.com"

# Configure Supabase credentials
config :udo, Udo.Supabase,
  url: System.get_env("SUPABASE_URL") || "https://vpunfymjuwypwbrrkroa.supabase.co",
  anon_key:
    System.get_env("SUPABASE_ANON_KEY") ||
      "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZwdW5meW1qdXd5cHdicnJrcm9hIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODcwOTc4MTEsImV4cCI6MjEwMjY3MzgxMX0.LzLWgOoyjDrZz4OL4zGiDZ4C130ymwTKg2swREapORk"



# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :udo, Udo.Mailer, adapter: Swoosh.Adapters.Local

# Card holds (Udo.Payments). Keys come from the environment in runtime.exs.
# The hold is the order total plus this buffer, so weighed items and approved
# replacements still fit; picking can't go over it.
config :udo, :payments_adapter, Udo.Payments.Stripe
config :udo, :auth_buffer, "0.15"

# Stripe Tax, per country: "exclusive" adds tax on top of the price (Udo.Payments.tax_behavior/1).
# A country not listed can't be taxed (checkout is refused). Only "exclusive" is supported by the
# order totals; "inclusive" stops the server at boot (Udo.Payments.check_tax_behavior!/1).
config :udo, :tax_behavior, %{"US" => "exclusive"}

# Background jobs for picking and payments: set per environment in runtime.exs
# (SWEEPER_ENABLED). Dev shares the Supabase DB with production, so it's off there.
config :udo, :sweeper, false

# Voice messages in order chat (Udo.Messages). runtime.exs turns them on
# (VOICE_MESSAGES_ENABLED) and names the private R2 bucket (CLOUDFLARE_R2_VOICE_BUCKET).
# playable_days: the apps can play a voice message this long after the order ends.
# retention_days: the file stays in R2 this long (proof for support and chargebacks),
# except reported messages and orders with evidence_hold, which are never auto-deleted.
config :udo, :voice_messages,
  enabled: false,
  bucket: nil,
  min_ms: 1_000,
  max_ms: 60_000,
  max_bytes: 1_000_000,
  per_order_count: 50,
  per_order_total_ms: 3_600_000,
  min_gap_s: 2,
  per_minute: 10,
  playable_days: 7,
  retention_days: 120

# Configure esbuild (the version is required)

# config :esbuild,
#   version: "0.25.4",
#   udo: [
#     args:
#       ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
#     cd: Path.expand("../assets", __DIR__),
#     env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
#   ]


# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  udo: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{
      "NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()],
      "VITE_API_AUTH_BASE_URL" =>
        System.get_env("VITE_API_AUTH_BASE_URL") ||
          System.get_env("API_AUTH_BASE_URL") ||
          System.get_env("API_BASE_URL") ||
          "https://tcdlm857gf.execute-api.us-east-1.amazonaws.com/dev/api/v1/"
    }
  ]


# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  udo: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Logs show [FILTERED] for these: a worker's phone location (offer route) never lands in logs.
config :phoenix, :filter_parameters, ["password", "lat", "lng"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
