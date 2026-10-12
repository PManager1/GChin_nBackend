defmodule UdoWeb.AdminPricingLiveTest do
  use UdoWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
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

    # A second Save button at the top right submits the same form.
    assert has_element?(view, ~s|#save-top[type="submit"][form="pricing-form"]|)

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
    # Charge before tax (tax is Stripe's, at checkout) 40 + 6.50 + 5 = 51.50; Stripe 2.9% + 0.30 = 1.79.
    # Keeps 6.50 − 12.00 − 1.79.
    assert view |> element("#try-keeps") |> render() =~ "-$7.29"
    assert has_element?(view, "#try-result", "From Stripe at checkout")
    assert has_element?(view, "#loss-warning")

    # Unsaved boxes change the preview: service fee $15 → charge 65.00, Stripe 2.19 → 20.00 − 12.00 − 2.19 = 5.81.
    view |> form("#pricing-form", p: %{"service_flat_cents" => "15.00"}) |> render_change()
    assert view |> element("#try-keeps") |> render() =~ "$5.81"
    refute has_element?(view, "#loss-warning")
    assert Checkout.pricing()["service_flat_cents"] == 150

    # The order inputs change it too: 1 item → driver 7.50.
    view |> form("#try-form", sample: %{"items" => "1"}) |> render_change()
    assert view |> element("#try-keeps") |> render() =~ "$10.31"
  end

  test "saving prices that lose money on sample orders warns, but still saves", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/pricing")

    html = view |> form("#pricing-form", p: %{"driver_base_cents" => "50.00"}) |> render_submit()
    assert html =~ "Grocery prices saved."
    assert has_element?(view, "#sample-losses", "U-DO loses")
    assert Checkout.pricing()["driver_base_cents"] == 5000
  end

  describe "Try it on the map" do
    test "pick a store branch and a customer by suggestion: road miles fill in and the map gets 2 markers and a route", %{conn: conn} do
      Udo.ZoneFixtures.stub_google()
      store = Udo.PickingFixtures.mock_store!("grocery")
      [branch] = Repo.all(from l in Udo.Brands.BrandLocation, where: l.brand_id == ^store.id)

      {:ok, view, _html} = live(conn, ~p"/admin/pricing")
      # The browser key, never the server key.
      assert has_element?(view, ~s|#pricing-map[data-key="browser-test-key"]|)

      # Each store in the list shows its address, and the picked one shows it below.
      assert has_element?(view, "#branch-form option", "Fresh Mart · Main — 1 Main St, Washington")
      view |> form("#branch-form", branch: branch.id) |> render_change()
      assert has_element?(view, "#store-address", "1 Main St, Washington")
      assert_push_event(view, "pricing_map", %{markers: [%{who: "store", color: "red"}]})

      view |> form("#loc-customer", q: "1600 Penn") |> render_change()
      assert has_element?(view, "#suggest-customer button", "1600 Pennsylvania Ave NW")

      view |> element("#suggest-customer button", "1600 Pennsylvania Ave NW") |> render_click()
      assert_push_event(view, "pricing_map", %{markers: [_, %{who: "customer", color: "green"}], polylines: [_]})

      miles = Udo.ZoneFixtures.road_miles({38.9, -77.03}, Udo.ZoneFixtures.white_house())
      expected = :erlang.float_to_binary(miles, decimals: 2)
      assert has_element?(view, ~s|input[name="sample[miles]"][value="#{expected}"]|)
      assert has_element?(view, "#pricing-legs", "(road)")
      refute has_element?(view, "#suggest-customer")
    end

    test "a driver spot adds the trip to the store, shown as preview-only pay", %{conn: conn} do
      Udo.ZoneFixtures.stub_google()
      store = Udo.PickingFixtures.mock_store!("grocery")
      [branch] = Repo.all(from l in Udo.Brands.BrandLocation, where: l.brand_id == ^store.id)
      {:ok, _} = Checkout.update_pricing(%{"driver_per_mile_cents" => "1.00"})

      {:ok, view, _html} = live(conn, ~p"/admin/pricing")
      view |> form("#branch-form", branch: branch.id) |> render_change()
      view |> form("#loc-driver", q: "1600 Penn") |> render_change()
      view |> element("#suggest-driver button", "1600 Pennsylvania Ave NW") |> render_click()

      assert has_element?(view, "#pricing-legs", "Driver → store")

      leg = Udo.ZoneFixtures.road_miles(Udo.ZoneFixtures.white_house(), {38.9, -77.03})
      # 10 items, store → customer still 3 mi: base 7.00 + 5.00 + 3 × 1.00, plus the leg.
      assert has_element?(view, "#driver-with-leg", Udo.Payments.cents_to_money(700 + 500 + round(100 * (3 + String.to_float(:erlang.float_to_binary(leg, decimals: 2))))))

      # With a customer too: driver → store is listed first, then store → customer.
      view |> form("#loc-customer", q: "1600 Penn") |> render_change()
      view |> element("#suggest-customer button", "1600 Pennsylvania Ave NW") |> render_click()
      legs = view |> element("#pricing-legs") |> render()
      assert :binary.match(legs, "Driver → store") < :binary.match(legs, "Store → customer")
    end

    test "picked driver and customer addresses are saved, can be reused and removed", %{conn: conn} do
      Udo.ZoneFixtures.stub_google()

      {:ok, view, _html} = live(conn, ~p"/admin/pricing")
      refute has_element?(view, "#saved-driver")

      view |> form("#loc-driver", q: "1600 Penn") |> render_change()
      view |> element("#suggest-driver button", "1600 Pennsylvania Ave NW") |> render_click()

      assert [%{"label" => label, "lat" => _, "lng" => _}] = get_in(Udo.Personalize.get(), ["adminPricing", "savedPlaces", "driver"])
      assert label =~ "1600 Pennsylvania Ave NW"
      assert has_element?(view, "#saved-driver", "1600 Pennsylvania Ave NW")
      refute has_element?(view, "#saved-customer")

      # Still there after a reload; picking it puts the driver on the map without Google.
      {:ok, view, _html} = live(conn, ~p"/admin/pricing")
      view |> element(~s|#saved-driver button[phx-click="saved_pick"]|) |> render_click()
      assert_push_event(view, "pricing_map", %{markers: [%{who: "driver", color: "blue"}]})
      assert has_element?(view, ~s|#loc-driver input[name="q"][value="#{label}"]|)

      view |> element(~s|#saved-driver button[phx-click="saved_remove"]|) |> render_click()
      refute has_element?(view, "#saved-driver")
      assert get_in(Udo.Personalize.get(), ["adminPricing", "savedPlaces", "driver"]) == []
    end

    test "Google down: the miles are the straight line × 1.3, and say so", %{conn: conn} do
      Udo.ZoneFixtures.stub_google(%{"routes" => fn _ -> :timeout end})
      store = Udo.PickingFixtures.mock_store!("grocery")
      [branch] = Repo.all(from l in Udo.Brands.BrandLocation, where: l.brand_id == ^store.id)

      {:ok, view, _html} = live(conn, ~p"/admin/pricing")
      view |> form("#branch-form", branch: branch.id) |> render_change()
      view |> form("#loc-customer", q: "1600 Penn") |> render_change()
      view |> element("#suggest-customer button", "1600 Pennsylvania Ave NW") |> render_click()

      assert has_element?(view, "#pricing-legs", "straight × 1.3")
    end
  end
end
