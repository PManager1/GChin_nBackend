defmodule UdoWeb.Api.AppConfigController do
  @moduledoc """
  GET /api/v1/appconfig (public): every client-safe key the apps need, in one response:
  Stripe publishable key, Google Maps keys (iOS / Android), Mapbox public token, Cloudinary,
  the company name.

  The apps fetch it once at launch, cache it, and fall back to the cache and then to
  their baked-in keys. A field is `null` when it isn't configured; the apps then keep
  what they have. `configVersion` is a hash of the values, so it changes when a key does.

  Only allowlisted values go out. Never add a secret here (Stripe secret or webhook
  secret, AWS, the SMS hook secret, a Supabase service-role key, the server Google key).
  The Supabase anon key is left out until RLS is on for every table it can reach.

  GET /api/v1/app-version (public): the force-update settings, see `version/2`.

  Also serves the web side of "Open App" (the mobile web header button):
  GET /open-app sends a phone to its store, and the two /.well-known files tell
  iOS and Android which app may open /open-app links once the apps support it.
  GET /d/CODE (a driver card's QR) counts the scan and opens the /drive invite page.
  """
  use UdoWeb, :controller
  require Logger

  def show(conn, _params) do
    config = client_config()

    conn
    |> put_resp_header("cache-control", "public, max-age=300")
    |> json(Map.put(config, :configVersion, version(config)))
  end

  # GET /api/v1/app-version (public): min versions, store links and the blocker screen
  # text for the 4 apps (see Udo.AppVersion). The old Go backend served the same 4
  # *_min_version keys, so old app builds keep working. A launch (launch=1 with app + v)
  # is counted for the "Versions in use" table on /a; return-to-front checks are not.
  def version(conn, params) do
    with "1" <- params["launch"],
         app when is_binary(app) <- params["app"],
         v when is_binary(v) <- params["v"] do
      Udo.AppVersion.record_seen(app, v)
    end

    json(conn, Udo.AppVersion.get())
  end

  # The allowlist. One line per key the apps may see.
  defp client_config do
    app = Application.get_env(:udo, :app_config, [])

    %{
      stripePublishableKey: Udo.Payments.publishable_key(),
      googleMapsKeyIos: present(app[:google_maps_key_ios]),
      googleMapsKeyAndroid: present(app[:google_maps_key_android]),
      mapboxPublicToken: mapbox_public_token(),
      cloudinaryCloud: present(app[:cloudinary_cloud]),
      cloudinaryUploadPreset: present(app[:cloudinary_upload_preset]),
      # Show "Continue with Google/Apple" (the switch on /admin).
      socialLogin: Udo.Auth.social_enabled?(),
      # iOS Help page email: the Contact email on /a/sitesettings (already public on /contact).
      supportEmail: present(Udo.SiteVariables.contact()["contact_email"]),
      # Company name on /a/sitesettings (already on every web page): the apps show it in place of "U-DO".
      companyName: Udo.SiteVariables.company_name()
    }
  end

  # OPEN APP START

  @doc "True when at least one store URL is set, so the header shows the Open App button."
  def open_app_enabled? do
    app = Application.get_env(:udo, :app_config, [])
    present(app[:ios_app_store_url]) != nil or present(app[:android_play_store_url]) != nil
  end

  # GET /open-app?to=/path. iPhone/iPad -> App Store, Android -> Play Store (page passed
  # as the install referrer), anything else or no store URL -> back to the page.
  def open_app(conn, params) do
    app = Application.get_env(:udo, :app_config, [])
    to = safe_path(params["to"])
    platform = platform(get_req_header(conn, "user-agent") |> List.first())

    target =
      case platform do
        :ios -> present(app[:ios_app_store_url])
        :android -> with url when is_binary(url) <- present(app[:android_play_store_url]), do: add_referrer(url, to)
        :other -> nil
      end

    # One line per tap so taps can be counted. Platform and page only, nothing about the user.
    Logger.info("open_app tap platform=#{platform} to=#{to}")

    if target, do: redirect(conn, external: target), else: redirect(conn, to: to)
  end

  # GET /d/CODE: the QR on a restaurant's driver card. Counts the scan (once per device per
  # day, via a cookie), then shows the invite page, which keeps the code even on iPhone (the
  # App Store passes nothing to the app). A bad code still lands on the page, without it.
  def driver_link(conn, %{"code" => raw}) do
    case Udo.Referrals.validate_code(raw) do
      {:ok, code} ->
        cookie = "d_seen_" <> code

        conn =
          if Map.has_key?(fetch_cookies(conn).cookies, cookie) do
            conn
          else
            platform = platform(get_req_header(conn, "user-agent") |> List.first())
            Logger.info("driver_card scan code=#{code} platform=#{platform}")
            put_resp_cookie(conn, cookie, "1", max_age: 24 * 60 * 60, http_only: true, same_site: "Lax")
          end

        redirect(conn, to: "/drive?" <> URI.encode_query(%{ref: code}))

      {:error, _} ->
        redirect(conn, to: "/drive")
    end
  end

  # GET /.well-known/apple-app-site-association (iOS universal links)
  def apple_app_site_association(conn, _params) do
    case present(Application.get_env(:udo, :app_config, [])[:ios_app_id]) do
      nil ->
        send_resp(conn, 404, "")

      app_id ->
        json(conn, %{applinks: %{details: [%{appIDs: [app_id], components: [%{"/" => "/open-app*"}]}]}})
    end
  end

  # GET /.well-known/assetlinks.json (Android app links)
  def assetlinks(conn, _params) do
    app = Application.get_env(:udo, :app_config, [])

    case {present(app[:android_package]), present(app[:android_sha256])} do
      {package, sha} when is_binary(package) and is_binary(sha) ->
        json(conn, [
          %{
            relation: ["delegate_permission/common.handle_all_urls"],
            target: %{namespace: "android_app", package_name: package, sha256_cert_fingerprints: [sha]}
          }
        ])

      _ ->
        send_resp(conn, 404, "")
    end
  end

  defp platform(ua) when is_binary(ua) do
    cond do
      ua =~ ~r/iPhone|iPad|iPod/ -> :ios
      ua =~ "Android" -> :android
      true -> :other
    end
  end

  defp platform(_), do: :other

  # Only a local path ("/x"), never "//host" or a full URL, so the link can't send people off-site.
  defp safe_path("/" <> rest = path) do
    if String.starts_with?(rest, ["/", "\\"]), do: "/", else: path
  end

  defp safe_path(_), do: "/"

  defp add_referrer(url, to) do
    sep = if String.contains?(url, "?"), do: "&", else: "?"
    url <> sep <> "referrer=" <> URI.encode_www_form(to)
  end

  # OPEN APP END

  # Only a public (pk.) Mapbox token; a secret sk. token set here by mistake is never served.
  defp mapbox_public_token do
    case present(Application.get_env(:udo, :mapbox_public_token)) do
      "pk." <> _ = token -> token
      _ -> nil
    end
  end

  defp present(value) when is_binary(value), do: if(String.trim(value) == "", do: nil, else: value)
  defp present(_), do: nil

  # First 8 hex chars of sha256 over the values, keys sorted.
  defp version(config) do
    payload = config |> Enum.sort() |> Enum.map(fn {k, v} -> [k, v] end) |> Jason.encode!()
    :crypto.hash(:sha256, payload) |> Base.encode16(case: :lower) |> binary_part(0, 8)
  end
end
