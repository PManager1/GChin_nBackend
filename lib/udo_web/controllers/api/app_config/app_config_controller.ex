defmodule UdoWeb.Api.AppConfigController do
  @moduledoc """
  GET /api/v1/appconfig (public): every client-safe key the apps need, in one response:
  Stripe publishable key, Google Maps keys (iOS / Android), Mapbox public token, Cloudinary.

  The apps fetch it once at launch, cache it, and fall back to the cache and then to
  their baked-in keys. A field is `null` when it isn't configured; the apps then keep
  what they have. `configVersion` is a hash of the values, so it changes when a key does.

  Only allowlisted values go out. Never add a secret here (Stripe secret or webhook
  secret, AWS, the SMS hook secret, a Supabase service-role key, the server Google key).
  The Supabase anon key is left out until RLS is on for every table it can reach.
  """
  use UdoWeb, :controller

  def show(conn, _params) do
    config = client_config()

    conn
    |> put_resp_header("cache-control", "public, max-age=300")
    |> json(Map.put(config, :configVersion, version(config)))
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
      socialLogin: Udo.Auth.social_enabled?()
    }
  end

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
