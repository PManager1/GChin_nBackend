defmodule UdoWeb.AdminCustomerServiceLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin)}
  end

  test "admin sees the mock tickets", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a/customerService")

    assert html =~ "Customer Service"
    assert html =~ "All Tickets"
    assert html =~ "6 tickets"
    assert html =~ "Martha"
    assert has_element?(view, "#ticket-TK-9928")
  end

  test "a category card filters the list, a second click clears it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/customerService")

    html = view |> element("#cat-safety") |> render_click()
    assert html =~ "Safety / Accident Tickets"
    assert has_element?(view, "#ticket-TK-5510")
    refute has_element?(view, "#ticket-TK-9928")

    html = view |> element("#cat-safety") |> render_click()
    assert html =~ "All Tickets"
    assert has_element?(view, "#ticket-TK-9928")
  end

  test "closing a ticket needs a reason, then shows it under Closed", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/customerService")

    view |> element("#ticket-TK-9928 button", "Close Ticket") |> render_click()
    assert has_element?(view, "#close-modal")

    # No reason: nothing happens.
    view |> form("#close-form", %{"reason" => "", "notes" => ""}) |> render_submit()
    assert has_element?(view, "#close-modal")

    view
    |> form("#close-form", %{"reason" => "Refunded", "notes" => "Sent $3"})
    |> render_submit()

    refute has_element?(view, "#close-modal")
    refute has_element?(view, "#ticket-TK-9928")
    assert render(view) =~ "5 open · 1 closed"

    html = view |> element("#cat-closed") |> render_click()
    assert html =~ "Closed Tickets"
    assert html =~ "Resolved: Refunded"
    assert html =~ "Sent $3"
  end

  test "chat window opens, sends a message and gets a reply", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/customerService")

    view |> element("#ticket-TK-9928 button[phx-value-role=customer]") |> render_click()

    assert has_element?(
             view,
             "#chat-window",
             "Chat started with Martha regarding ticket #TK-9928"
           )

    view |> element("#chat-window form") |> render_submit(%{"text" => "Hello there"})
    assert has_element?(view, "#chat-window", "Hello there")

    # The fake reply comes later; send it now instead of waiting.
    [chat_id] = Regex.run(~r/chat-messages-(\d+)/, render(view), capture: :all_but_first)
    send(view.pid, {:auto_reply, String.to_integer(chat_id)})
    assert render(view) =~ ~r/Thank you|How long|update please|appreciate|anything else/

    view |> element("#chat-window button", "✕") |> render_click()
    refute has_element?(view, "#chat-window")
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/customerService")
  end
end
