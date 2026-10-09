defmodule UdoWeb.Api.AppConfigControllerTest do
  # Changes the global :stripe config, so it can't run alongside other tests.
  use UdoWeb.ConnCase, async: false

  @path "/api/v1/appconfig"
  @allowlist ~w(configVersion stripePublishableKey googleMapsKeyIos googleMapsKeyAndroid
                 mapboxPublicToken cloudinaryCloud cloudinaryUploadPreset socialLogin)

  setup do
    saved = for key <- [:stripe, :app_config, :mapbox_public_token], do: {key, Application.get_env(:udo, key)}
    on_exit(fn -> Enum.each(saved, fn {key, value} -> Application.put_env(:udo, key, value) end) end)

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
end
