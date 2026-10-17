defmodule UdoWeb.AdminCallsLiveTest do
  use UdoWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures, only: [admin!: 1]

  alias Udo.{Call, Calls, Repo}

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  defp call!(attrs \\ %{}) do
    {:ok, call} =
      Calls.create(
        Map.merge(%{"restaurant_name" => "Taco Spot", "phone" => "2025550147"}, attrs),
        nil
      )

    call
  end

  setup %{conn: conn} do
    admin = admin!("Jay")
    {:ok, conn: login(conn, admin), admin: admin}
  end

  test "non-admins are sent home" do
    assert {:error, {:redirect, %{to: "/"}}} = live(login(build_conn(), user!()), ~p"/a/calls")
  end

  test "shows a row and a phone card with tap-to-call and quick buttons", %{conn: conn} do
    call = call!(%{"contact_name" => "Maria", "city" => "Arlington", "state" => "VA"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    assert has_element?(view, "#call-#{call.id}", "Taco Spot")
    assert has_element?(view, ~s|#call-#{call.id} a[href="tel:+12025550147"]|)
    # The phone card (shown under 640px) has the same call link and buttons.
    assert has_element?(
             view,
             ~s|#call-card-#{call.id} a[href="tel:+12025550147"]|,
             "(202) 555-0147"
           )

    assert has_element?(view, ~s|#call-card-#{call.id} button[data-role="log"]|)
  end

  test "Edit on each row and card opens the edit modal for that record", %{conn: conn} do
    call = call!(%{"restaurant_name" => "Pho 99"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    assert has_element?(view, ~s|#call-card-#{call.id} button[data-role="edit"]|)
    refute has_element?(view, "#call-modal")

    view |> element(~s|#call-#{call.id} button[data-role="edit"]|) |> render_click()
    assert has_element?(view, "#call-form-title", "Edit call")
    assert has_element?(view, ~s|#call-form input[name="call[restaurant_name]"][value="Pho 99"]|)
  end

  test "the Edit modal loads the latest comment and saves changes to it", %{conn: conn} do
    call = call!(%{"comment" => "Call back after lunch"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element(~s|#call-#{call.id} button[data-role="edit"]|) |> render_click()

    assert has_element?(
             view,
             ~s|#call-form textarea[name="call[comment]"]|,
             "Call back after lunch"
           )

    view
    |> form("#call-form", %{"call" => %{"comment" => "Call back after 3pm"}})
    |> render_submit()

    assert Enum.map(Repo.get!(Call, call.id).comments, & &1["text"]) == ["Call back after 3pm"]
  end

  test "status shows only in the modal; priority buttons save on one click", %{conn: conn} do
    call = call!()
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    refute has_element?(view, "button[data-status]")

    view |> element(~s|#call-#{call.id} button[data-priority="high"]|) |> render_click()
    assert Repo.get!(Call, call.id).priority == "high"

    view |> element(~s|#call-#{call.id} button[data-role="edit"]|) |> render_click()

    assert has_element?(
             view,
             ~s|#call-form select[name="call[status]"] option[value="left_voicemail"]|
           )
  end

  test "a row shows only its picked tags; the modal picks several at once", %{conn: conn} do
    call = call!(%{"tags" => ["hot_lead"]})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    assert has_element?(view, ~s|#call-#{call.id} span[data-tag="hot_lead"]|, "Hot lead")
    refute has_element?(view, ~s|#call-#{call.id} [data-tag="uses_grubhub"]|)
    assert has_element?(view, ~s|#call-#{call.id} button[data-role="tags"]|, "Edit tags")
    refute has_element?(view, "#tags-modal")

    view |> element(~s|#call-#{call.id} button[data-role="tags"]|) |> render_click()
    assert has_element?(view, "#tags-modal", "Uses Grubhub")
    assert has_element?(view, ~s|#tags-modal input[value="hot_lead"][checked]|)

    view
    |> form("#tags-form", %{"tags" => ["", "uses_grubhub", "owner_spoke"]})
    |> render_submit()

    assert Repo.get!(Call, call.id).tags == ["uses_grubhub", "owner_spoke"]
    refute has_element?(view, "#tags-modal")
    assert has_element?(view, ~s|#call-#{call.id} span[data-tag="uses_grubhub"]|)

    # Unticking everything clears the tags.
    view |> element(~s|#call-#{call.id} button[data-role="tags"]|) |> render_click()
    view |> form("#tags-form", %{"tags" => [""]}) |> render_submit()
    assert Repo.get!(Call, call.id).tags == []
  end

  test "the follow-up picker works on other open statuses too", %{conn: conn} do
    call = call!(%{"status" => "interested"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element(~s|#call-#{call.id} button[data-role="follow-up"]|) |> render_click()
    assert has_element?(view, "#row-picker-#{call.id}", "Follow up when? (optional)")

    view
    |> form("#row-picker-#{call.id} form", %{"at" => "2026-12-01T09:00"})
    |> render_submit()

    saved = Repo.get!(Call, call.id)
    assert saved.status == "interested"
    assert saved.follow_up_at == ~U[2026-12-01 14:00:00.000000Z]
  end

  test "Log call counts the call and shows the commenter's name", %{conn: conn} do
    call = call!()
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element(~s|#call-#{call.id} button[data-role="log"]|) |> render_click()

    view
    |> form("#row-log-#{call.id}", %{"status" => "no_answer", "comment" => "said call after 3pm"})
    |> render_submit()

    saved = Repo.get!(Call, call.id)
    assert saved.call_count == 1
    assert saved.status == "no_answer"
    assert has_element?(view, "#call-#{call.id}", "Jay: said call after 3pm")
  end

  test "the search bar on top finds rows and switches to All calls", %{conn: conn} do
    pho = call!(%{"restaurant_name" => "Pho 99", "city" => "Arlington"})
    taco = call!(%{"restaurant_name" => "Taco Spot", "city" => "Reston"})
    {:ok, view, _html} = live(conn, ~p"/a/calls?tab=follow-ups")

    view |> form("#calls-search", %{"q" => "arlington"}) |> render_change()
    assert_patch(view, ~p"/a/calls?q=arlington")
    assert has_element?(view, "#call-#{pho.id}")
    refute has_element?(view, "#call-#{taco.id}")
  end

  test "clicking a column header sorts and keeps it in the URL", %{conn: conn} do
    call!(%{"restaurant_name" => "Bravo"})
    call!(%{"restaurant_name" => "Alpha"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element(~s|#calls-all button[data-sort="name"]|) |> render_click()
    assert_patch(view, ~p"/a/calls?sort=name")
    html = render(view)
    assert :binary.match(html, "Alpha") < :binary.match(html, "Bravo")

    view |> element(~s|#calls-all button[data-sort="name"]|) |> render_click()
    assert_patch(view, ~p"/a/calls?dir=desc&sort=name")
    html = render(view)
    assert :binary.match(html, "Bravo") < :binary.match(html, "Alpha")
  end

  test "a row stays listed whatever status or priority is clicked, until Delete", %{conn: conn} do
    call = call!()
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    for status <- ~w(not_interested wrong_number do_not_call signed_up) do
      view |> element(~s|#call-#{call.id} button[data-status="#{status}"]|) |> render_click()
      assert has_element?(view, "#call-#{call.id}"), status
    end

    view |> element(~s|#call-#{call.id} button[data-priority="low"]|) |> render_click()
    assert has_element?(view, "#call-#{call.id}")

    view |> element(~s|#call-#{call.id} button[data-role="delete"]|) |> render_click()
    refute has_element?(view, "#call-#{call.id}")
  end

  test "Follow-ups tab groups rows and the tab shows a count", %{conn: conn} do
    now = DateTime.utc_now()

    late =
      call!(%{
        "restaurant_name" => "Late",
        "status" => "follow_up",
        "follow_up_at" => DateTime.add(now, -3600, :second)
      })

    later =
      call!(%{
        "restaurant_name" => "Later",
        "status" => "interested",
        "follow_up_at" => DateTime.add(now, 5 * 86_400, :second)
      })

    _none = call!(%{"restaurant_name" => "No date"})

    {:ok, view, _html} = live(conn, ~p"/a/calls")
    assert has_element?(view, "#fu-badge", "1")

    view |> element("#tab-follow-ups") |> render_click()
    assert_patch(view, ~p"/a/calls?tab=follow-ups")
    assert has_element?(view, "#fu-overdue #call-#{late.id}")
    assert has_element?(view, "#fu-upcoming #call-#{later.id}")
    refute render(view) =~ "No date"
  end

  test "delete shows Undo, which brings the row back", %{conn: conn} do
    call = call!()
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element(~s|#call-#{call.id} button[data-role="delete"]|) |> render_click()
    assert Repo.get!(Call, call.id).deleted_at
    refute has_element?(view, "#call-#{call.id}")
    assert has_element?(view, "#undo-toast", "Deleted Taco Spot")

    view |> element("#undo-delete") |> render_click()
    refute Repo.get!(Call, call.id).deleted_at
    assert has_element?(view, "#call-#{call.id}")
  end

  test "New call saves and warns about a phone already on file", %{conn: conn} do
    call!(%{"restaurant_name" => "Pho 99"})
    {:ok, view, _html} = live(conn, ~p"/a/calls")

    view |> element("#call-new") |> render_click()
    view |> form("#call-form", %{"call" => %{"phone" => "(202) 555-0147"}}) |> render_change()
    assert has_element?(view, "#call-dup-warning", "Pho 99")

    view
    |> form("#call-form", %{
      "call" => %{
        "restaurant_name" => "Pho 99 Arlington",
        "phone" => "(202) 555-0147",
        "status" => "new",
        "tags" => ["", "uses_doordash"],
        "comment" => "first call"
      }
    })
    |> render_submit()

    assert [new] = Repo.all(from c in Call, where: c.restaurant_name == "Pho 99 Arlington")
    assert new.tags == ["uses_doordash"]
    assert [%{"text" => "first call", "by_name" => "Jay"}] = new.comments
    assert render(view) =~ "Same phone as: Pho 99 (call)"
  end
end
