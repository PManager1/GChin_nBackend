defmodule UdoWeb.Router do
  use UdoWeb, :router

  pipeline :browser do
    plug :redirect_old_domain
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {UdoWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    # plug :fetch_current_scope_for_user
    # plug :fetch_current_user # <--- Make sure this plug is here
    # plug UdoWeb.UserAuth, :fetch_current_user   # <- controller routes
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # udonow.com was the old web address. Web pages there move to bigshiftco.com for good (301),
  # same path and query. Only the :browser pipeline: the API and the app-link files
  # (/.well-known) still answer on both domains, so old app builds keep working.
  @old_hosts ~w(udonow.com www.udonow.com)

  def redirect_old_domain(%Plug.Conn{host: host} = conn, _opts) when host in @old_hosts do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn
    |> put_status(:moved_permanently)
    |> redirect(external: "https://bigshiftco.com" <> conn.request_path <> query)
    |> halt()
  end

  def redirect_old_domain(conn, _opts), do: conn

  pipeline :api_auth do
    plug UdoWeb.Plugs.ApiAuth
  end

  # Signed-in admin only (Bearer token + Udo.Admin.AdminUsers.admin?/1). 401 / 403 otherwise.
  pipeline :admin_api do
    plug UdoWeb.Plugs.ApiAuth, admin: true
  end

  # Open App button + the files iOS/Android check before letting a link open the app.
  scope "/", UdoWeb.Api do
    get "/open-app", AppConfigController, :open_app
    # Driver card QR (printed by restaurants): count the scan, then the /drive invite page.
    get "/d/:code", AppConfigController, :driver_link
    get "/.well-known/apple-app-site-association", AppConfigController, :apple_app_site_association
    get "/.well-known/assetlinks.json", AppConfigController, :assetlinks
  end

  scope "/", UdoWeb do
    pipe_through :browser

    post "/session", SessionController, :create
    # Google / Apple browser flow (callback first: it must not match :provider)
    get "/auth/oauth/callback", SessionController, :oauth_callback
    get "/auth/oauth/:provider", SessionController, :oauth_start
    # Web chat voice player (session login; range requests for Safari)
    get "/chat/audio/:id", Api.MessageController, :web_audio
    delete "/session", SessionController, :delete
    # Admin CSV of /a/refer (checks admin itself; before the /a/refer/:user_id page)
    get "/a/refer/export.csv", Api.ReferralController, :export_csv
    # Old admin links (bookmarks, texts already sent) → the same page under /a.
    get "/admin", PageController, :old_admin
    get "/admin/*path", PageController, :old_admin
    get "/storeclaim", PageController, :old_storeclaim
    # The driver card and order-direct slips PDFs on /merchant.
    get "/merchant/card.pdf", PageController, :merchant_card
    get "/merchant/slips.pdf", PageController, :merchant_slips
    # Legal pages (privacy, terms, trademarks): plain controller pages, one URL per section.
    get "/legal", LegalController, :index
    get "/legal/:section", LegalController, :show
    # The old /privacy page moved to /legal/privacy-policy (old links, texts and app builds).
    get "/privacy", LegalController, :old_privacy

    # Place the live route here

  live_session :authenticated_access,
      # on_mount: [{UdoWeb.UserAuth, :mount_current_user}] do
      # UdoWeb.TalkToJay: notes each page's route, so the layout knows where the button shows.
      on_mount: [{UdoWeb.UserAuth, :mount_current_user}, UdoWeb.HeaderHooks, UdoWeb.TalkToJay] do
        live "/", HomeLive, :index
        live "/settings", SettingsLive, :index
        live "/profile", ProfileLive, :index
        live "/grocery", GroceryLive, :index
        live "/availability", AvailabilityLive
        live "/orders", OrderLive, :index
        live "/orders/:id", OrderDetailLive, :show
        live "/chat", ChatLive, :index
        live "/gstore/:id", GStoreLive, :index
        live "/gstore/:brand_id/category/:slug", GStore.CategoryLive, :index
        live "/store/:id", StoreLive, :index
        live "/checkout", CheckoutLive, :index
        live "/checkout/complete", CheckoutCompleteLive, :index
        live "/about", AboutLive, :index
        live "/owner", OwnerLive, :index
        live "/influencer", InfluencerLive, :index
        live "/merchant", MerchantLive, :index
        live "/drive", DriverInviteLive, :index
        live "/contact", ContactLive, :index
        live "/journey", JourneyLive, :index
        live "/claimstore", ClaimStoreLive, :index
        live "/merchant-terms", ClaimStoreLive, :terms
        live "/how", HowItWorksLive, :index
        live "/a", AdminLive, :index
        live "/a/orders", AdminOrdersLive, :index
        live "/a/users", AdminUsersLive, :index
        live "/a/zone-interests", AdminZoneInterestsLive, :index
        live "/a/leads", AdminLeadsLive, :index
        live "/a/calls", AdminCallsLive, :index
        live "/a/pricing", AdminPricingLive, :index
        live "/a/sitesettings", AdminSiteSettingsLive, :index
        live "/a/selfie", AdminSelfieLive, :index
        live "/a/todo", AdminTodoLive, :index
        live "/a/finmodel", AdminFinModelLive, :index
        live "/a/refer", AdminReferralsLive, :index
        live "/a/refer/:user_id", AdminReferralsLive, :show
    end
end

# Place this outside of the browser scope, right before the final `end` of the module
  scope "/api/v1", UdoWeb.Api do
    pipe_through :api

    # Stripe → us. Authenticated by its signature, not a session.
    post "/stripe/webhook", StripeWebhookController, :create
    # Stripe's onboarding page sends the worker back here (signed token, never an account id).
    get "/stripe/connect/refresh", PaymentController, :connect_refresh
    get "/stripe/connect/return", PaymentController, :connect_return
    # Private delivery photos: the signed token in the link is the permission (10 minutes).
    get "/delivery_photos/*key", UdoWeb.UploadImageController, :delivery_photo, alias: false

    # Supabase Auth → us: deliver the OTP it generated, via AWS SNS. Signed, no session.
    post "/auth/sms-hook", SmsHookController, :create

    # Talk to Jay widget (UdoWeb.TalkToJay): saves a lead and texts the admin. No login; rate limited.
    post "/talk-to-jay", TalkToJayController, :create

    post "/auth/send-otp", AuthControllerM, :send_otp
    post "/auth/verify-otp", AuthControllerM, :verify_otp
    # Google / Apple for the apps (same reply as verify-otp)
    post "/auth/id-token", AuthControllerM, :id_token
    post "/auth/exchange", AuthControllerM, :exchange

    # iOS home screen feed (All / Food / Drinks tabs)
    get "/homefeed", HomeFeedController, :index

    # Legacy point check (old app builds call it without a token). Informational only.
    post "/check-zone", ZoneController, :check_zone

    # Client-safe keys for all apps (Stripe pk, ...). Fetched at launch, no token.
    get "/appconfig", AppConfigController, :show

    # Force update: min version + store link + message per app (ic/ip/ac/ap). Checked at launch, no token.
    get "/app-version", AppConfigController, :version
  end



  # Admin tools (SUS, IC Brands screens). Every route here needs a signed-in admin.
  scope "/api/v1/admin", UdoWeb.Admin do
    pipe_through [:api, :admin_api]

    get "/brands/:brand_id/products", ProductController, :index
    # iOS aisle items: add one item, upload a photo (R2, becomes primary), pick the primary image
    post "/brands/:brand_id/products", ProductController, :create
    post "/brands/:brand_id/products/:id/image", ProductController, :upload_image
    put "/brands/:brand_id/products/:id/primary-image", ProductController, :set_primary_image
    put "/brands/:brand_id/products/:id/images", ProductController, :update_images
    delete "/brands/:brand_id/products/:id", ProductController, :delete
    post "/brands/:brand_id/upload_products", ProductController, :upload_products
    delete "/brands/:brand_id/products", ProductController, :delete_all

    # Restaurant / local-business menus (replace-only upload)
    get "/brands/:brand_id/menu", MenuController, :show
    put "/brands/:brand_id/menu", MenuController, :update
    patch "/brands/:brand_id/products/:id", ProductController, :update

    # Brand location routes live in the "/api/v1", UdoWeb scope below (this scope prefixes UdoWeb.Admin).

    get    "/polygons", GeofenceController, :index
    post   "/polygons", GeofenceController, :create
    put    "/polygons/:id", GeofenceController, :update
    delete "/polygons/:id", GeofenceController, :delete

    # Tagging tab: parent → child tag mappings
    get    "/tag-parents", TagParentController, :index
    post   "/tag-parents", TagParentController, :create
    put    "/tag-parents/:id", TagParentController, :update
    delete "/tag-parents/:id", TagParentController, :delete


  end

  # Users and orders hold customer data: signed-in admins only.
  scope "/api/v1/admin", UdoWeb.Admin do
    pipe_through [:api, :admin_api]

    get "/users", AdminUserController, :index
    get "/users/:id", AdminUserController, :show
    get "/users/:id/addresses", AdminUserController, :addresses
    patch "/users/:id/role", AdminUserController, :update_roles
    patch "/users/:id/status", AdminUserController, :update_status
    delete "/users/:id", AdminUserController, :delete

    get "/orders", AdminOrderController, :index
    delete "/orders/:id", AdminOrderController, :delete
    patch "/orders/:id/status", AdminOrderController, :update_status
  end

  # Admin APIs under /a (the new name for /admin). Same admin lock as above.
  scope "/api/v1/a", UdoWeb.Admin do
    pipe_through [:api, :admin_api]

    # Restaurant call log (Udo.Calls, same rules as /a/calls)
    get "/calls", AdminCallController, :index
    get "/calls/follow-ups", AdminCallController, :follow_ups
    get "/calls/:id", AdminCallController, :show
    post "/calls", AdminCallController, :create
    patch "/calls/:id", AdminCallController, :update
    post "/calls/:id/log", AdminCallController, :log
    post "/calls/:id/comments", AdminCallController, :add_comment
    delete "/calls/:id", AdminCallController, :delete
    post "/calls/:id/restore", AdminCallController, :restore
  end

  # Admin tools served by UdoWeb controllers (same paths as before). Needs a signed-in admin.
  scope "/api/v1", UdoWeb do
    pipe_through [:api, :admin_api]

    get "/admin/brands", BrandController, :index
    post "/admin/brands", BrandController, :create
    get "/admin/personalize", BrandController, :personalize
    put "/admin/personalize", BrandController, :update_personalize
    post "/admin/brands/:id/open", BrandController, :open
    put "/admin/brands/:id", BrandController, :update
    delete "/admin/brands/:id", BrandController, :delete
    delete "/admin/brands/:id/carousel", BrandController, :delete_carousel
    get "/admin/brand-tags", BrandController, :brand_tags
    get "/admin/categories", Admin.CategoryController, :index

    # Image uploads to Cloudflare R2 (optional "folder" field, default "Brands")
    post "/admin/brands/:id/logo", UploadImageController, :brand_logo
    post "/admin/brands/:id/banner", UploadImageController, :brand_banner
    post "/admin/brands/:id/carousel", UploadImageController, :brand_carousel

    # Brand location writes. :id is the brand id on the /brands/:id/... and /admin/brands/:id/... paths.
    post "/brands/:id/locations", BrandLocationController, :create
    post "/brands/:id/locations/fetch-google", BrandLocationController, :fetch_google
    delete "/brands/:id/locations", BrandLocationController, :delete_all
    post "/admin/brands/:id/locations", BrandLocationController, :create
    delete "/admin/brands/:id/locations", BrandLocationController, :delete_all
    put "/admin/locations/:id", BrandLocationController, :update
    delete "/admin/locations/:id", BrandLocationController, :delete
  end


  # Public brand reads (storefront, apps). No token.
  scope "/api/v1", UdoWeb do
    pipe_through :api

    get "/brands/:id/menuOnline", BrandController, :menu_online

    # iOS TagHome (Pizza, Burgers, ...). Must stay above "/brands/:id" or "sectioned" is read as an id.
    get "/brands/sectioned", BrandController, :sectioned

    # iOS brand typeahead used by IC builds since June 2026. Public, like the Go API. Must stay above "/brands/:id".
    get "/brands/search-by-tag", Api.SearchController, :search_by_tag

    # Add these two routes for individual brand views:
    get "/brands/:id", BrandController, :show
    get "/brands/:brand_id/aisles", Admin.ProductController, :index
    get "/brands", BrandController, :public_index
    get "/brands/:id/locations", BrandLocationController, :index

    # Address autocomplete
    get "/autocomplete", BrandLocationController, :autocomplete

  end


  # Protected resource routes under /api (requires a valid Bearer token)
  # Profile endpoint matching the /api/ convention


  # scope "/api", UdoWeb.Api do
  scope "/api/v1", UdoWeb.Api do
    pipe_through [:api, :api_auth]

    get "/me", ProfileController, :show

    # Push notifications: apps register their device token after login
    post "/saveDeviceToken", DeviceTokenController, :create

    # Phone step, connected logins, delete account (Udo.Auth)
    post "/auth/phone/send", AuthControllerM, :phone_send
    post "/auth/phone/verify", AuthControllerM, :phone_verify
    post "/auth/phone/merge", AuthControllerM, :phone_merge
    get "/auth/logins", AuthControllerM, :logins
    delete "/auth/logins/:provider", AuthControllerM, :unlink
    post "/auth/oauth-ticket", AuthControllerM, :oauth_ticket
    delete "/account", AuthControllerM, :delete_account

    get "/profile", ProfileController, :show
    patch "/profile", ProfileController, :update
    patch "/profile/image", ProfileController, :update_profile_image

    # Habits API (Custom routes above resources!)
    get "/habits/chart", HabitController, :show_chart
    resources "/habits", HabitController, except: [:new, :edit]

    resources "/spanish", SpanishController, except: [:new, :edit]

    # "active" must stay above "/carts/:brand_id" or it's read as a store id.
    get  "/carts/active", CartController, :active
    get  "/carts/:brand_id", CartController, :show
    delete "/carts/:brand_id", CartController, :clear
    put  "/carts/:brand_id/items", CartController, :put_item
    post "/carts/:brand_id/merge", CartController, :merge
    post "/carts/:brand_id/items", CartController, :add_item
    put  "/carts/:brand_id/items/:product_key", CartController, :update_quantity



    get    "/addresses", AddressController, :index
    post   "/addresses", AddressController, :create
    put    "/addresses/:id/set-default", AddressController, :set_default
    put    "/addresses/:id", AddressController, :update
    delete "/addresses/:id", AddressController, :delete

    # Generic image upload to Cloudflare R2 (optional "folder" field, default "Brands")
    post "/upload/image", UdoWeb.UploadImageController, :create, alias: false

    # iOS search screen (SearchFood.swift): brand autocomplete + recent searches + visited stores
    get    "/search", SearchController, :index
    post   "/search/history", SearchController, :record
    delete "/search/history", SearchController, :clear

    # Service-area check before payment. Saves and orders re-check on the server anyway.
    post "/orders/check-address", OrderController, :check_address

    get  "/orders", OrderController, :index
    post "/orders", OrderController, :create
    get  "/orders/:id", OrderController, :show
    post "/orders/:id/reorder", OrderController, :reorder

    # Same flow as the web address modal: check right after picking, then the waitlist
    post "/addresses/check", ZoneController, :check_address
    post "/zone-interest", ZoneController, :join

    get "/chat/threads", MessageController, :threads
    get "/orders/:order_id/messages", MessageController, :index
    post "/orders/:order_id/messages", MessageController, :create
    # Chat image: multipart "image" + optional "body", "sender_lat", "sender_lng", "sender_accuracy_m"
    post "/orders/:order_id/messages/image", MessageController, :create_image
    post "/orders/:order_id/messages/read", MessageController, :read
    # Voice messages (private R2 bucket, served only through us)
    post "/orders/:order_id/messages/voice", MessageController, :create_voice
    get "/messages/:id/audio", MessageController, :audio
    post "/messages/:id/played", MessageController, :played
    post "/messages/:id/report", MessageController, :report

    # Card hold for a checkout; then POST /orders with paymentIntentId.
    post "/payments/intents", PaymentController, :create_intent
    post "/payments/quote", PaymentController, :quote
    # The publishable key for card flows outside checkout (Add Payment Method, Wallet).
    get "/payments/config", PaymentController, :config

    # Saved card, one per user (paths the apps already call, from the Go backend).
    get    "/stripe/payment-method", PaymentController, :saved_card
    post   "/stripe/attach-payment-method", PaymentController, :attach_card
    delete "/stripe/payment-method", PaymentController, :delete_card

    # Live picking, worker side (providers only). Live updates: channel "order:<id>".
    get   "/worker/orders", WorkerOrderController, :index
    get   "/worker/orders/:id", WorkerOrderController, :show
    post  "/worker/orders/:id/claim", WorkerOrderController, :claim
    post  "/worker/orders/:id/unclaim", WorkerOrderController, :unclaim
    patch "/worker/orders/:id/items/:line_id", WorkerOrderController, :update_item
    post  "/worker/orders/:id/complete", WorkerOrderController, :complete
    post  "/worker/orders/:id/start_delivery", WorkerOrderController, :start_delivery
    post  "/worker/orders/:id/deliver", WorkerOrderController, :deliver
    get   "/worker/brands/:brand_id/products", WorkerOrderController, :search_products
    # New-order offers (live: channel "offers:lobby"). Accept = the claim above.
    get   "/worker/online", WorkerOrderController, :online
    post  "/worker/online", WorkerOrderController, :set_online
    post  "/worker/selfie", WorkerOrderController, :selfie
    get   "/worker/offers/:id", WorkerOrderController, :offer
    post  "/worker/offers/:id/decline", WorkerOrderController, :decline
    post  "/worker/offers/:id/route", WorkerOrderController, :offer_route
    # Worker pay (Stripe Connect Express): earnings, bank setup, the worker's Stripe dashboard.
    get   "/worker/earnings", PaymentController, :earnings
    post  "/worker/payouts/onboard", PaymentController, :onboard
    post  "/worker/payouts/dashboard", PaymentController, :payouts_dashboard
    # FIX: temporary mock orders for testers. Remove before launch.
    post   "/worker/mock_order", WorkerOrderController, :mock_order
    delete "/worker/mock_orders", WorkerOrderController, :delete_mock_orders
    # The customer's answer to a proposed replacement.
    post  "/orders/:id/items/:line_id/review", OrderController, :review
    post  "/orders/:id/cancel", OrderController, :cancel

  end



  # Protected routes (requires a valid Bearer token via api_auth plug)
  scope "/api/auth", UdoWeb.Api do
    pipe_through [:api, :api_auth]
    post "/logout", AuthControllerM, :logout
  end



  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:udo, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: UdoWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

end





  ## Authentication routes

  # scope "/", UdoWeb do
  #   pipe_through [:browser, :redirect_if_user_is_authenticated]

  #   get "/users/register", UserRegistrationController, :new
  #   post "/users/register", UserRegistrationController, :create
  # end

  # scope "/", UdoWeb do
  #   pipe_through [:browser, :require_authenticated_user]

  #   get "/users/settings", UserSettingsController, :edit
  #   put "/users/settings", UserSettingsController, :update
  #   get "/users/settings/confirm-email/:token", UserSettingsController, :confirm_email
  # end

  # scope "/", UdoWeb do
  #   pipe_through [:browser]

  #   get "/users/log-in", UserSessionController, :new
  #   get "/users/log-in/:token", UserSessionController, :confirm
  #   post "/users/log-in", UserSessionController, :create
  #   delete "/users/log-out", UserSessionController, :delete
  # end
