defmodule UdoWeb.Api.AppConfigControllerTest do
  # Changes the global :stripe config, so it can't run alongside other tests.
  use UdoWeb.ConnCase, async: false

  @path "/api/v1/appconfig"
  @allowlist ~w(configVersion stripePublishableKey googleMapsKeyIos googleMapsKeyAndroid
                 mapboxPublicToken cloudinaryCloud cloudinaryUploadPreset socialLogin supportEmail companyName)

  setup do
    saved = for key <- [:stripe, :app_config, :mapbox_public_token], do: {key, Application.get_env(:udo, key)}
    on_exit(fn -> Enum.each(saved, fn {key, value} -> Application.put_env(:udo, key, value) end) end)
    # Udo.SiteVariables keeps one in-memory copy for everyone: start and end on the defaults.
    Udo.SiteVariables.clear_cache()
    on_exit(&Udo.SiteVariables.clear_cache/0)

    Application.put_env(:udo, :app_config,
      google_maps_key_ios: "ios-maps-key",
      google_maps_key_android: "android-maps-key",
      cloudinary_cloud: "cloud-x",
      cloudinary_upload_preset: "preset-x"
    )

    Application.put_env(:udo, :mapbox_public_token, "pk.mapbox-public")
    {:ok, stripe: Application.get_env(:udo, :stripe)}
  end

  defp put_pk(stripe, pk), do: Application.put_env(:udo, :stripe, Keyword.put(stripe, :publishable_key, pk))

  test "no token needed: returns every client key and a version", %{conn: conn} do
    conn = get(conn, @path)
    body = json_response(conn, 200)

    assert %{"stripePublishableKey" => "pk_test_fake", "googleMapsKeyIos" => "ios-maps-key",
             "googleMapsKeyAndroid" => "android-maps-key", "mapboxPublicToken" => "pk.mapbox-public",
             "cloudinaryCloud" => "cloud-x", "cloudinaryUploadPreset" => "preset-x"} = body
    assert body["configVersion"] =~ ~r/\A[0-9a-f]{8}\z/
    assert get_resp_header(conn, "cache-control") == ["public, max-age=300"]
  end

  for {label, pk} <- [{"blank", ""}, {"wrong-mode", "pk_live_x"}] do
    test "a #{label} publishable key is null, still 200", %{conn: conn, stripe: stripe} do
      put_pk(stripe, unquote(pk))

      assert %{"stripePublishableKey" => nil} = conn |> get(@path) |> json_response(200)
    end
  end

  test "blank or unset values are null", %{conn: conn} do
    Application.put_env(:udo, :app_config, google_maps_key_ios: "  ", cloudinary_cloud: "")
    Application.delete_env(:udo, :mapbox_public_token)

    body = conn |> get(@path) |> json_response(200)
    for field <- ~w(googleMapsKeyIos googleMapsKeyAndroid mapboxPublicToken cloudinaryCloud cloudinaryUploadPreset),
        do: assert(body[field] == nil, field)
  end

  test "supportEmail is the Contact email from /a/sitesettings, null when not set", %{conn: conn} do
    assert %{"supportEmail" => nil} = conn |> get(@path) |> json_response(200)

    {:ok, _} = Udo.SiteVariables.update(%{"contact_email" => "help@acme.com"})
    assert %{"supportEmail" => "help@acme.com"} = build_conn() |> get(@path) |> json_response(200)
  end

  test "companyName is the Company Name from /a/sitesettings", %{conn: conn} do
    assert %{"companyName" => "BigShift"} = conn |> get(@path) |> json_response(200)

    {:ok, _} = Udo.SiteVariables.update(%{"company_name" => "Acme Eats"})
    assert %{"companyName" => "Acme Eats"} = build_conn() |> get(@path) |> json_response(200)
  end

  test "a secret (sk.) Mapbox token is never served", %{conn: conn} do
    Application.put_env(:udo, :mapbox_public_token, "sk.mapbox-secret")

    conn = get(conn, @path)
    assert json_response(conn, 200)["mapboxPublicToken"] == nil
    refute conn.resp_body =~ "sk.mapbox-secret"
  end

  test "only allowlisted keys go out, and no secret appears anywhere", %{conn: conn} do
    conn = get(conn, @path)
    assert conn |> json_response(200) |> Map.keys() |> Enum.sort() == Enum.sort(@allowlist)

    sms = Application.get_env(:udo, :sms)
    stripe = Application.get_env(:udo, :stripe)

    for secret <- [stripe[:secret_key], stripe[:webhook_secret], sms[:hook_secret],
                   sms[:aws_secret_access_key], sms[:aws_access_key_id],
                   Application.get_env(:udo, :google_maps_api_key)] do
      refute conn.resp_body =~ secret
    end
  end

  test "the version is stable, and changes when a key changes", %{conn: conn, stripe: stripe} do
    v1 = conn |> get(@path) |> json_response(200) |> Map.fetch!("configVersion")
    assert build_conn() |> get(@path) |> json_response(200) |> Map.fetch!("configVersion") == v1

    put_pk(stripe, "pk_test_other")
    refute build_conn() |> get(@path) |> json_response(200) |> Map.fetch!("configVersion") == v1
  end

  describe "GET /api/v1/app-version (force update)" do
    test "no token needed: the 4 old min keys, store links and messages", %{conn: conn} do
      {:ok, _} = Udo.AppVersion.update(%{"ac_min_version" => "1.2", "pro_update_title" => "Update for jobs"})
      body = conn |> get("/api/v1/app-version") |> json_response(200)

      assert %{"ic_min_version" => "0.0.0", "ip_min_version" => "0.0.0", "ac_min_version" => "1.2",
               "ap_min_version" => "0.0.0", "pro_update_title" => "Update for jobs",
               "customer_update_title" => "Update required"} = body

      for app <- ~w(ic ip ac ap), do: assert(Map.has_key?(body, "#{app}_store_url"))
    end

    test "launch=1 counts a launch; a return-to-front check does not", %{conn: conn} do
      get(conn, "/api/v1/app-version", app: "ic", v: "1.2.0", launch: "1")
      get(build_conn(), "/api/v1/app-version", app: "ic", v: "1.2.0")

      assert [%{version: "1.2.0", count: 1}] = Udo.AppVersion.seen()["ic"]
    end

    test "a bad app or version still gets the settings", %{conn: conn} do
      assert %{"ic_min_version" => "0.0.0"} =
               conn |> get("/api/v1/app-version", app: "zz", v: "x", launch: "1") |> json_response(200)
    end
  end

  describe "Open App (mobile web header button)" do
    @iphone "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148"
    @android "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36"
    @desktop "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/537.36 Chrome/120.0 Safari/537.36"

    setup do
      Application.put_env(:udo, :app_config,
        ios_app_store_url: "https://apps.apple.com/app/id123",
        android_play_store_url: "https://play.google.com/store/apps/details?id=com.udo",
        ios_app_id: "TEAM.com.udonowapp.app",
        android_package: "com.udo",
        android_sha256: "AA:BB"
      )

      :ok
    end

    defp open_app(ua, to), do: build_conn() |> put_req_header("user-agent", ua) |> get("/open-app", to: to)

    test "iPhone goes to the App Store" do
      assert redirected_to(open_app(@iphone, "/profile")) == "https://apps.apple.com/app/id123"
    end

    test "Android goes to Google Play with the page as the referrer" do
      assert redirected_to(open_app(@android, "/gstore/b1")) ==
               "https://play.google.com/store/apps/details?id=com.udo&referrer=%2Fgstore%2Fb1"
    end

    test "a desktop browser goes back to the page" do
      assert redirected_to(open_app(@desktop, "/gstore/b1?q=milk")) == "/gstore/b1?q=milk"
    end

    test "no store URL set: goes back to the page" do
      Application.put_env(:udo, :app_config, [])
      assert redirected_to(open_app(@iphone, "/profile")) == "/profile"
    end

    for bad <- ["//evil.com", "https://evil.com", "/\\evil.com", ""] do
      test "an off-site `to` (#{inspect(bad)}) falls back to /" do
        assert redirected_to(open_app(@desktop, unquote(bad))) == "/"
      end
    end

    test "apple-app-site-association lists the iOS app for /open-app links", %{conn: conn} do
      body = conn |> get("/.well-known/apple-app-site-association") |> json_response(200)

      assert %{"applinks" => %{"details" => [%{"appIDs" => ["TEAM.com.udonowapp.app"],
                                               "components" => [%{"/" => "/open-app*"}]}]}} = body
    end

    test "assetlinks.json lists the Android package and cert", %{conn: conn} do
      assert [%{"target" => %{"package_name" => "com.udo", "sha256_cert_fingerprints" => ["AA:BB"]}}] =
               conn |> get("/.well-known/assetlinks.json") |> json_response(200)
    end

    test "both link files are 404 when the app ids aren't set", %{conn: conn} do
      Application.put_env(:udo, :app_config, [])
      assert conn |> get("/.well-known/apple-app-site-association") |> response(404)
      assert build_conn() |> get("/.well-known/assetlinks.json") |> response(404)
    end

    test "the header shows the Open App button only when a store URL is set", %{conn: conn} do
      {:ok, _view, html} = Phoenix.LiveViewTest.live(conn, "/")
      assert html =~ ~s(id="open-app")
      assert html =~ "Open App"

      Application.put_env(:udo, :app_config, [])
      {:ok, _view, html} = Phoenix.LiveViewTest.live(build_conn(), "/")
      refute html =~ ~s(id="open-app")
    end
  end

  describe "GET /d/:code (driver card QR)" do
    import ExUnit.CaptureLog

    # The test log level is :warning; let this controller's :info scan line through.
    setup do
      Logger.put_module_level(UdoWeb.Api.AppConfigController, :info)
      on_exit(fn -> Logger.delete_module_level(UdoWeb.Api.AppConfigController) end)
    end

    test "opens the invite page with the code, and counts a scan once per device per day", %{conn: conn} do
      log =
        capture_log([level: :info], fn ->
          first = get(conn, "/d/k7p2")
          assert redirected_to(first) == "/drive?ref=K7P2"
          assert %{max_age: 86_400, http_only: true} = first.resp_cookies["d_seen_K7P2"]
        end)

      assert log =~ "driver_card scan code=K7P2"

      # Same device again (its cookie comes back): no second scan.
      again =
        capture_log([level: :info], fn ->
          conn = build_conn() |> put_req_cookie("d_seen_K7P2", "1") |> get("/d/K7P2")
          assert redirected_to(conn) == "/drive?ref=K7P2"
        end)

      refute again =~ "driver_card scan"
    end

    test "a bad code still lands on the invite page, without it", %{conn: conn} do
      assert redirected_to(get(conn, "/d/%3Cx%3E")) == "/drive"
    end
  end
end
