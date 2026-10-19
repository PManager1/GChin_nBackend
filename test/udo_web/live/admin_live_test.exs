defmodule UdoWeb.AdminLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Repo

  setup %{conn: conn} do
    user = user!()
    Repo.insert!(%AdminProfile{id: user.id, roles: ["admin"]})
    token = Udo.Accounts.generate_user_session_token(user)

    {:ok, conn: init_test_session(conn, %{"user_token" => token})}
  end

  test "shows the cards copied from the SUS-this admin, linking to SUS-this", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a")

    assert html =~ "Users Management"
    assert html =~ "Zone Interests"
    assert html =~ "App updates - Min Version"
    assert has_element?(view, ~s|a[href="http://localhost:5000/admin/users"]|, "Open Users Page")

    assert has_element?(
             view,
             ~s|a[href="http://localhost:5000/admin/brandinfo"]|,
             "open BrandInfo"
           )
  end

  test "Customer Service card shows open tickets by category and links to its page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a")

    assert html =~ "6 open"
    assert html =~ "🚨 Safety / Accident: 2"
    assert html =~ "🍕 Missing Items: 2"
    assert has_element?(view, ~s|a[href="/a/customerService"]|, "Open Customer Service")
  end

  test "admin pages have no site header", %{conn: conn} do
    for path <-
          ~w(/a /a/orders /a/users /a/zone-interests /a/pricing /a/sitesettings /a/refer /a/todo) do
      {:ok, view, _html} = live(conn, path)
      refute has_element?(view, "header"), "#{path} still shows the header"
    end
  end

  describe "App updates - Min Version card" do
    test "lowering or keeping a min saves right away", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      view |> form("#min-version-form", mv: %{"ic_min_version" => "0.0.0"}) |> render_submit()

      refute has_element?(view, "#min-version-confirm")
      assert Udo.AppVersion.get()["ic_min_version"] == "0.0.0"
    end

    test "raising a min asks first, with the launches that would be blocked", %{conn: conn} do
      for _ <- 1..2, do: Udo.AppVersion.record_seen("ac", "1.0")
      {:ok, view, _html} = live(conn, ~p"/a")

      html =
        view |> form("#min-version-form", mv: %{"ac_min_version" => "1.2"}) |> render_submit()

      assert html =~ "AC min 0.0.0 → 1.2."
      assert html =~ "2 launches in the last 30 days are below this"
      assert html =~ "No one has opened version 1.2 yet"
      assert Udo.AppVersion.get()["ac_min_version"] == "0.0.0"

      view |> element("button", "Yes, save") |> render_click()
      assert Udo.AppVersion.get()["ac_min_version"] == "1.2"
    end

    test "cancel on the confirm saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")
      view |> form("#min-version-form", mv: %{"ip_min_version" => "3.0"}) |> render_submit()
      view |> element("button", "Cancel") |> render_click()

      refute has_element?(view, "#min-version-confirm")
      assert Udo.AppVersion.get()["ip_min_version"] == "0.0.0"
    end

    test "a bad version shows an error and saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      html =
        view |> form("#min-version-form", mv: %{"ic_min_version" => "abc"}) |> render_submit()

      assert html =~ "use numbers like 1.2.0"
      assert Udo.AppVersion.get()["ic_min_version"] == "0.0.0"
    end

    test "the preview follows the typing, and saving the message never changes a min", %{
      conn: conn
    } do
      {:ok, _} = Udo.AppVersion.update(%{"ap_min_version" => "1.1"})
      {:ok, view, _html} = live(conn, ~p"/a")

      view
      |> form("#update-message-form", msg: %{"pro_update_title" => "Update to keep getting jobs"})
      |> render_change()

      assert view |> element("#preview-pro") |> render() =~ "Update to keep getting jobs"

      view
      |> form("#update-message-form", msg: %{"pro_update_title" => "Update to keep getting jobs"})
      |> render_submit()

      assert Udo.AppVersion.get()["pro_update_title"] == "Update to keep getting jobs"
      assert Udo.AppVersion.get()["ap_min_version"] == "1.1"
    end

    test "versions in use, with a tag on versions below the min", %{conn: conn} do
      Udo.AppVersion.record_seen("ic", "1.0")
      Udo.AppVersion.record_seen("ic", "1.3")
      {:ok, _} = Udo.AppVersion.update(%{"ic_min_version" => "1.2"})
      {:ok, view, _html} = live(conn, ~p"/a")

      seen = view |> element("#seen-ic") |> render()
      assert seen =~ "1.3"
      assert seen =~ "1.0"
      assert seen =~ "will be blocked"
      assert view |> element("#seen-ac") |> render() =~ "No launches reported yet."
    end
  end

  describe "drag-and-drop card order" do
    # Ids of the cards in a grid, in the order they appear on the page.
    defp card_order(html, prefix) do
      Regex.scan(~r/id="#{prefix}([^"]+)"/, html, capture: :all_but_first) |> List.flatten()
    end

    test "a new order is saved for everyone and shown on the next visit", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      render_hook(view, "reorder_cards", %{"ids" => ["zones", "orders", "min-version"]})

      saved = Udo.Personalize.get()["adminDashboard"]["cardOrder"]
      assert Enum.take(saved, 3) == ["zones", "orders", "min-version"]
      # Cards missing from the list are added back at the end.
      assert length(saved) == 13 + 24

      {:ok, _view, html} = live(conn, ~p"/a")
      assert html |> card_order("dash-") |> Enum.take(3) == ["zones", "orders", "min-version"]
    end

    test "a card added after the order was saved shows in its default spot", %{conn: conn} do
      # A saved order from before the Site Settings card existed.
      before = ~w(orders sus-fin-models sus-pricing sus-push-notifications)
      Udo.Personalize.update(%{"adminDashboard" => %{"cardOrder" => before}})

      {:ok, _view, html} = live(conn, ~p"/a")
      order = card_order(html, "dash-")

      assert Enum.take(order, 5) == ~w(orders notify-providers min-version active-users drivers)
      i = Enum.find_index(order, &(&1 == "sus-pricing"))
      assert Enum.at(order, i + 1) == "sus-site-settings"
    end

    test "unknown ids are dropped", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      render_hook(view, "reorder_cards", %{"ids" => ["nope", "drivers", "drivers"]})

      saved = Udo.Personalize.get()["adminDashboard"]["cardOrder"]
      refute "nope" in saved
      assert hd(saved) == "drivers"
      assert saved == Enum.uniq(saved)
    end

    test "SUS-this cards and our cards can be mixed in one order", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      render_hook(view, "reorder_cards", %{
        "ids" => ["sus-pricing", "orders", "sus-users-management"]
      })

      {:ok, _view, html} = live(conn, ~p"/a")

      assert html |> card_order("dash-") |> Enum.take(3) == [
               "sus-pricing",
               "orders",
               "sus-users-management"
             ]
    end
  end

  describe "search bar" do
    test "hides cards that don't match the title or description", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      view |> form("#card-search", q: "refund") |> render_change()

      assert has_element?(view, "#dash-refunds:not(.hidden)")
      assert has_element?(view, "#dash-orders.hidden")

      # SUS-this cards match on their description too ("neighborhoods" is only in Zone Interests').
      view |> form("#card-search", q: "NEIGHBORHOODS") |> render_change()
      assert has_element?(view, "#dash-sus-zone-interests:not(.hidden)")
      assert has_element?(view, "#dash-refunds.hidden")
    end

    test "shows a message when nothing matches, and everything again when cleared", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a")

      view |> form("#card-search", q: "zzzz") |> render_change()
      assert has_element?(view, "#no-cards")

      view |> form("#card-search", q: "") |> render_change()
      refute has_element?(view, "#no-cards")
      refute has_element?(view, "#admin-cards > .hidden")
    end
  end
end
