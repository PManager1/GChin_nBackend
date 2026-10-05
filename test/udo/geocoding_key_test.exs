defmodule Udo.GeocodingKeyTest do
  # Not async: changes the global :google_maps_api_key config.
  use ExUnit.Case, async: false

  import Udo.ZoneFixtures

  alias Udo.Geocoding

  test "fails closed without an API key, without calling Google" do
    stub_google()
    Application.put_env(:udo, :google_maps_api_key, nil)
    on_exit(fn -> Application.put_env(:udo, :google_maps_api_key, "test-key") end)

    assert Geocoding.geocode_text("1600 Pennsylvania Ave, Washington, DC") ==
             {:error, :geocode_failed}

    assert Geocoding.place_details("dc", nil) == {:error, :geocode_failed}
    assert Geocoding.autocomplete("1600 Penn", nil) == []
    refute_received {:google_called, _, _}
  end
end
