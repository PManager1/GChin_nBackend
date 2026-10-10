defmodule UdoWeb.AdminPricingLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Payments.Checkout
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin)}
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/pricing")
  end

  test "the /admin Pricing card opens this page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin")
    assert has_element?(view, ~s|a[href="/admin/pricing"]|, "Open Pricing")
  end

  test "shows today's prices and saves new ones", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing")
    assert has_element?(view, ~s|input[name="p[delivery_base_cents]"][value="5.00"]|)
    assert has_element?(view, ~s|input[name="p[service_flat_cents]"][value="1.50"]|)
    assert has_element?(view, ~s|input[name="p[max_delivery_cents]"][value=""]|)

    html = view |> form("#pricing-form", p: %{"delivery_per_mile_cents" => "1.25", "service_bps" => "2"}) |> render_submit()
    assert html =~ "Grocery prices saved."

    assert %{"delivery_per_mile_cents" => 125, "service_bps" => 200, "max_delivery_cents" => nil} = Checkout.pricing()
  end

  test "a bad value shows an error and saves nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing")

    html = view |> form("#pricing-form", p: %{"delivery_base_cents" => "", "service_bps" => "abc"}) |> render_submit()
    assert html =~ "enter a number"
    assert html =~ "Nothing was saved."
    assert Checkout.pricing()["delivery_base_cents"] == 500
  end

  test "the Restaurants tab is only a note: no form, no saving", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing?tab=restaurants")
    assert has_element?(view, "#restaurants-note", "Restaurant prices are still $5.00 delivery + $1.50 service.")
    refute has_element?(view, "#pricing-form")

    view |> element("#tab-grocery") |> render_click()
    assert has_element?(view, "#pricing-form")
  end

  test "the preview follows the boxes and subtracts Stripe's estimated cut", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing")

    # Default prices, $40 cart, 10 items, $5 tip: fees 6.50, driver 12.00 → a loss.
    # Charge 40 + 6.50 + 3.20 tax + 5 = 54.70; Stripe 2.9% + 0.30 = 1.89. Keeps 6.50 − 12.00 − 1.89.
    assert view |> element("#try-keeps") |> render() =~ "-$7.39"
    assert has_element?(view, "#loss-warning")

    # Unsaved boxes change the preview: service fee $15 → 20.00 − 12.00 − 2.28 = 5.72.
    view |> form("#pricing-form", p: %{"service_flat_cents" => "15.00"}) |> render_change()
    assert view |> element("#try-keeps") |> render() =~ "$5.72"
    refute has_element?(view, "#loss-warning")
    assert Checkout.pricing()["service_flat_cents"] == 150

    # The order inputs change it too: 1 item → driver 7.50.
    view |> form("#try-form", sample: %{"items" => "1"}) |> render_change()
    assert view |> element("#try-keeps") |> render() =~ "$10.22"
  end

  test "saving prices that lose money on sample orders warns, but still saves", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing")

    html = view |> form("#pricing-form", p: %{"driver_base_cents" => "50.00"}) |> render_submit()
    assert html =~ "Grocery prices saved."
    assert has_element?(view, "#sample-losses", "U-DO loses")
    assert Checkout.pricing()["driver_base_cents"] == 5000
  end
end
