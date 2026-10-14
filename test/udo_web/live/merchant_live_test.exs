defmodule UdoWeb.MerchantLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    Udo.SiteVariables.clear_cache()
    on_exit(fn -> Udo.SiteVariables.clear_cache() end)
  end

  test "GET /merchant shows the merchant home", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/merchant")

    assert html =~ "Ben&#39;s Pho House"
    assert html =~ "Mockup · names, counts and numbers are sample data"
    assert html =~ "Lock your founding seat."
    # Same savings math as /howitworks: 20 orders a day, $30, 30% → $4,763 a month.
    assert has_element?(view, "#savingsHas", "$4,763")
    assert has_element?(view, "#savingsHas", "$57,159")
    assert has_element?(view, "#savingsHas", "+$7.83")
    assert has_element?(view, "#stepsDone", "1")
    assert has_element?(view, ~s|#merchant-page[phx-hook]|)
  end

  test "savings math matches /howitworks" do
    s = UdoWeb.MerchantLive.savings(%{orders: 20, avg: 30, rate: 30}, %{count: 6, avg: 30})
    assert Float.round(s.per_order, 2) == 7.83
    assert round(s.monthly) == 4763
    assert round(s.kept) == 47
  end

  test "preview switch hides the savings and shows the calculator link", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    view |> element("#tEstimate") |> render_click()
    refute has_element?(view, "#savingsHas")
    assert has_element?(view, "#savingsEmpty", "How much are the big apps keeping?")
  end

  test "importing a menu link marks the menu step done", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    assert has_element?(view, "#menuChip", "Not done")
    view |> form("#menuLinkForm", %{menu_link: "https://www.doordash.com/store/x"}) |> render_submit()
    assert has_element?(view, "#menuChip", "Done")
    assert has_element?(view, "#menuDone", "42 items")
    assert has_element?(view, "#stepsDone", "2")
  end

  test "send reminder marks the driver as reminded", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    view |> element(~s|button[phx-value-name="Sam O."]|) |> render_click()
    assert has_element?(view, ~s|button[phx-value-name="Sam O."][disabled]|, "Reminder sent")
    assert has_element?(view, ~s|button[phx-value-name="Priya N."]|, "Send reminder")
  end
end
