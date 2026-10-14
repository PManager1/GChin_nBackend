defmodule UdoWeb.AdminFinModelLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Repo
  alias UdoWeb.AdminFinModelLive

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin)}
  end

  test "the Fin Models card on /a links to the page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a")
    assert has_element?(view, ~s|a[href="/a/finmodel"]|)
  end

  test "shows the default table with its totals", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    assert has_element?(view, "#c-0-customer_pays", "$47.67")
    assert has_element?(view, "#c-0-restaurant_keeps", "$24.15")
    assert has_element?(view, "#c-0-driver_total", "$7.50")
    assert has_element?(view, ~s|input[name="c[0][platform]"][value="~$6.40"]|)

    assert has_element?(
             view,
             ~s|input[name="c[0][platform_note]"][value="(13.5% of order value)"]|
           )

    assert has_element?(view, ~s|input[name="c[0][food_note]"][value="(menu marked up $4.50)"]|)

    assert has_element?(
             view,
             ~s|input[name="c[0][driver_note]"][value="minimum, often more with distance"]|
           )

    assert has_element?(view, ~s|input[name="c[0][driver_total_note]"][value="+"]|)
    assert has_element?(view, ~s|input[name="c[0][card_note]"][value="covered by app"]|)
    assert has_element?(view, ~s|input[name="c[1][commission_note]"][value="flat"]|)

    assert has_element?(view, "#c-1-customer_pays", "$41.99")
    assert has_element?(view, "#c-1-restaurant_keeps", "$27.60")
    assert has_element?(view, ~s|input[name="c[1][card]"][value="0.90"]|)
    assert has_element?(view, "#c-1-driver_total", "$12.49")
    assert has_element?(view, ~s|input[name="c[1][platform]"][value="$1.00"]|)

    assert has_element?(view, "#fin-customer-saved", "saves $5.68")
    assert has_element?(view, "#fin-driver-more", "$4.99 more")
    assert has_element?(view, "#fin-restaurant-more", "$3.45 more")
    assert has_element?(view, "#fin-platform-more", "$5.40 less")
  end

  test "restaurant and platform boxes update the summary too", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    view
    |> form("#fin-model-form", c: %{"1" => %{"commission" => "15", "platform" => "$8.00"}})
    |> render_change()

    assert has_element?(view, "#fin-restaurant-more", "$10.05 less")
    assert has_element?(view, "#fin-platform-more", "$1.60 more")
  end

  test "the summary flips its words when BigShift costs the customer more", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    view |> form("#fin-model-form", c: %{"1" => %{"delivery" => "20"}}) |> render_change()
    assert has_element?(view, "#fin-customer-saved", "pays $8.33 more")
  end

  test "typing a new tip updates the totals; Save keeps it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    view |> form("#fin-model-form", c: %{"1" => %{"tip" => "6"}}) |> render_change()
    assert has_element?(view, "#c-1-customer_pays", "$42.99")
    assert has_element?(view, "#c-1-driver_total", "$13.49")
    assert has_element?(view, "#fin-customer-saved", "saves $4.68")
    assert has_element?(view, "#fin-driver-more", "$5.99 more")

    view |> form("#fin-model-form", c: %{"1" => %{"tip" => "6"}}) |> render_submit()

    {:ok, view, _html} = live(conn, ~p"/a/finmodel")
    assert has_element?(view, ~s|input[name="c[1][tip]"][value="6"]|)
    assert has_element?(view, "#c-1-customer_pays", "$42.99")
  end

  test "number boxes get the ↑/↓ stepper; the name boxes don't", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    assert has_element?(view, ~s|#fin-model-form[phx-hook]|)
    assert has_element?(view, ~s|input[name="c[0][tip]"][data-step]|)
    refute has_element?(view, ~s|input[name="c[0][name]"][data-step]|)
    refute has_element?(view, ~s|input[name="c[0][driver_note]"][data-step]|)
  end

  test "Reset puts the default numbers back", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/finmodel")

    view |> form("#fin-model-form", c: %{"0" => %{"tip" => "9"}}) |> render_change()
    view |> element("#fin-reset") |> render_click()
    assert has_element?(view, "#c-0-customer_pays", "$47.67")
  end

  test "calc/1 treats blank and bad numbers as 0" do
    result =
      AdminFinModelLive.calc(%{"food" => "$10", "service" => "", "tip" => "abc"})

    assert Decimal.eq?(result.restaurant_keeps, 10)
    assert Decimal.eq?(result.customer_pays, 10)
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/finmodel")
  end
end
