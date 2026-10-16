defmodule UdoWeb.DriverInviteLiveTest do
  # Not async: the leads limits table is shared by every test.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.{Lead, Leads, Repo}

  setup do
    Leads.reset_limits()
    on_exit(fn -> Leads.reset_limits() end)
  end

  # The code of an owner whose restaurant Jay approved (only approved names are shown to drivers).
  defp seat_code!(restaurant) do
    owner = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550100"})

    Repo.insert!(%Udo.Brands.Brand{
      id: Udo.Brands.Brand.new_id(),
      name: restaurant,
      brand_type: "restaurant",
      is_active: false,
      owner_user_id: owner.id,
      owner_approved_at: DateTime.utc_now() |> DateTime.truncate(:second)
    })

    owner.referral_code
  end

  test "names the restaurant that invited the driver", %{conn: conn} do
    code = seat_code!("Ben's Pho House")
    {:ok, view, _html} = live(conn, "/drive?ref=" <> String.downcase(code))

    assert has_element?(view, "#invite-h", "Ben's Pho House invited you to drive with BigShift")
  end

  test "an unknown or sample code gets the general heading", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/drive?ref=K7P2")
    assert has_element?(view, "#invite-h", "You're invited to drive with BigShift")

    {:ok, view, _html} = live(conn, "/drive")
    assert has_element?(view, "#invite-h", "You're invited to drive with BigShift")
  end

  test "shows the texts consent and a privacy link", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/drive?ref=K7P2")

    assert has_element?(view, "#driver-consent", "By continuing you agree to get texts from BigShift about driving.")
    assert has_element?(view, "#driver-consent", "Reply STOP to opt out.")
    assert has_element?(view, ~s|#driver-consent a[href="/legal/privacy-policy"]|)
  end

  test "saves the driver with the code and consent, then shows the app buttons", %{conn: conn} do
    {:ok, _} = Udo.AppVersion.update(%{"ip_store_url" => "https://apps.apple.com/app/pros", "ap_store_url" => "https://play.google.com/store/apps/details?id=pros"})
    code = seat_code!("Ben's Pho House")
    {:ok, view, _html} = live(conn, "/drive?ref=" <> code)

    view |> form("#driver-form", driver: %{name: "Sam", phone: "(202) 555-0123"}) |> render_submit()

    assert has_element?(view, "#driver-saved")
    assert has_element?(view, ~s|#ios-store[href="https://apps.apple.com/app/pros"]|)
    assert has_element?(view, ~s|#android-store[href="https://play.google.com/store/apps/details?id=pros"]|)

    lead = Repo.get_by!(Lead, source: "driver_ref", phone: "2025550123")
    assert %{"ref_code" => ^code, "restaurant" => "Ben's Pho House", "consent" => true, "consent_at" => _} = lead.data
  end

  test "a bad phone shows an error and saves nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/drive?ref=K7P2")

    view |> form("#driver-form", driver: %{name: "Sam", phone: "555"}) |> render_submit()

    assert has_element?(view, "#driver-error", "Please enter a 10-digit mobile number.")
    refute has_element?(view, "#driver-saved")
    refute Repo.get_by(Lead, source: "driver_ref", name: "Sam", phone: "555")
  end
end
