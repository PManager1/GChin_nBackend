defmodule UdoWeb.AdminLeadsLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.{Lead, Repo}

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  defp lead!(attrs) do
    Repo.insert!(
      struct(
        %Lead{
          source: "talk_to_jay",
          kind: "other",
          name: "Sam",
          phone: "2025550147",
          data: %{"page" => "/contact", "text" => "sent"}
        },
        attrs
      )
    )
  end

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin), admin: admin}
  end

  test "open leads first; text failed and repeat badges; tap-to-call", %{conn: conn} do
    old = lead!(%{name: "Old Done", status: "done", checked_at: DateTime.utc_now()})
    new = lead!(%{name: "New Open", data: %{"page" => "/owner", "text" => "failed"}})

    {:ok, view, html} = live(conn, ~p"/a/leads")

    assert has_element?(view, "#leads-open #lead-#{new.id}")
    assert has_element?(view, "#leads-done #lead-#{old.id}")
    assert html =~ "Text failed"
    assert html =~ "2nd request"
    assert has_element?(view, ~s|a[href="tel:+12025550147"]|)
  end

  test "store claims show the business and role, tagged store_claim", %{conn: conn} do
    lead =
      lead!(%{
        source: "store_claim",
        kind: "restaurant",
        name: "Maria Lopez",
        data: %{"business" => "Maria's Tacos", "role" => "Owner", "address" => "1 Main St", "page" => "/claimstore"}
      })

    {:ok, view, _html} = live(conn, ~p"/a/leads")

    assert has_element?(view, "#lead-#{lead.id}", "Maria's Tacos · Owner")
    assert has_element?(view, "#lead-#{lead.id}", "restaurant · store_claim")
    assert has_element?(view, ~s|#lead-#{lead.id} td[title="1 Main St"]|)
  end

  test "seat claims show restaurant, zip and code; same phone as a store claim gets the repeat badge",
       %{conn: conn} do
    lead!(%{source: "store_claim", kind: "restaurant", data: %{"business" => "Pho House", "ref" => "K7M2QX4"}})

    seat =
      lead!(%{
        source: "seat_claim",
        kind: "restaurant",
        data: %{"restaurant" => "Pho House", "zip" => "20003", "ref_code" => "K7M2QX4", "page" => "/owner", "text" => "sent"}
      })

    wait = lead!(%{source: "owner_waitlist", kind: "restaurant", name: "Toronto", phone: nil, email: "a@b.ca", data: %{"zip" => "M5V 2T6"}})

    {:ok, view, html} = live(conn, ~p"/a/leads")

    assert has_element?(view, "#lead-#{seat.id}", "Pho House · 20003 · code K7M2QX4")
    assert has_element?(view, "#lead-#{wait.id}", "zip M5V 2T6 · waitlist")
    assert html =~ "Pho House · ref K7M2QX4"
    assert html =~ "2nd request"
  end

  test "check off, undo, delete", %{conn: conn, admin: admin} do
    lead = lead!(%{})
    {:ok, view, _html} = live(conn, ~p"/a/leads")

    view |> element("#lead-#{lead.id} button[aria-label]") |> render_click()
    assert %{status: "done", checked_by: by} = Repo.get!(Lead, lead.id)
    assert by == admin.id
    assert has_element?(view, "#leads-done #lead-#{lead.id}")

    view |> element("#lead-#{lead.id} button[aria-label]") |> render_click()
    assert %{status: "open", checked_at: nil} = Repo.get!(Lead, lead.id)

    view |> element("#lead-#{lead.id} button[phx-click=delete]") |> render_click()
    refute Repo.get(Lead, lead.id)
  end

  test "Called moves the lead to Done; Undo brings it back; delete asks first", %{conn: conn} do
    lead = lead!(%{name: "Sam Lee"})
    {:ok, view, _html} = live(conn, ~p"/a/leads")

    assert has_element?(view, ~s|#lead-#{lead.id} button[data-confirm*="Sam Lee"]|, "Delete")

    html =
      view
      |> element("#leads-open #lead-#{lead.id} button[data-role=called]", "Called")
      |> render_click()

    assert html =~ "Marked as called."
    assert has_element?(view, "#leads-done #lead-#{lead.id}")
    assert Repo.get!(Lead, lead.id).status == "done"

    view
    |> element("#leads-done #lead-#{lead.id} button[data-role=called]", "Undo")
    |> render_click()

    assert has_element?(view, "#leads-open #lead-#{lead.id}")
  end

  test "kind filter", %{conn: conn} do
    r = lead!(%{name: "Resto", kind: "restaurant", phone: "2025550001"})
    d = lead!(%{name: "Driver", kind: "driver", phone: "2025550002"})

    {:ok, view, _html} = live(conn, ~p"/a/leads?kind=restaurant")
    assert has_element?(view, "#lead-#{r.id}")
    refute has_element?(view, "#lead-#{d.id}")
  end

  test "the Leads card on /a shows the open count", %{conn: conn} do
    lead!(%{})
    {:ok, view, html} = live(conn, ~p"/a")
    assert has_element?(view, ~s|a[href="/a/leads"]|)
    assert html =~ "1 open"
  end

  test "non-admins are sent away" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/leads")
  end

  test "restaurant requests: most requested card and zip in the row", %{conn: conn} do
    for _ <- 1..2 do
      lead!(%{source: "restaurant_request", kind: "customer", name: "Ben's Pho", phone: nil,
              data: %{"zip" => "20003", "restaurant_key" => "bens pho", "page" => "/"}})
    end

    {:ok, view, html} = live(conn, ~p"/a/leads")

    assert has_element?(view, "#top-requests", "Ben's Pho")
    assert has_element?(view, "#top-requests", "2 requests")
    assert html =~ "zip 20003"
  end

  describe "seat claims" do
    defp seat!(data \\ %{}) do
      lead!(%{
        source: "seat_claim",
        kind: "restaurant",
        name: "Lu",
        phone: "2025550" <> (System.unique_integer([:positive]) |> rem(1000) |> Integer.to_string() |> String.pad_leading(3, "0")),
        data: Map.merge(%{"restaurant" => "Mama Lu's Kitchen", "zip" => "20002", "ref_code" => "LU-KITCHEN"}, data)
      })
    end

    test "Confirm store: city and state prefilled from the zip, then locked", %{conn: conn, admin: admin} do
      lead = seat!()
      {:ok, view, _html} = live(conn, ~p"/a/leads")

      view |> element(~s|#lead-#{lead.id} [data-role="confirm-store"]|) |> render_click()
      assert has_element?(view, ~s|#confirm-city[value="Washington"]|)
      assert has_element?(view, ~s|#confirm-state[value="DC"]|)

      view |> form("#confirm-seat-form", %{city: " ", state: "DC"}) |> render_submit()
      assert has_element?(view, "#confirm-error", "Add the city.")

      html = view |> form("#confirm-seat-form", %{city: "Washington", state: "DC"}) |> render_submit()
      assert html =~ "Store confirmed. It links when they log in."
      refute has_element?(view, "#confirm-seat")
      assert has_element?(view, "#lead-#{lead.id}", "confirmed · links when they log in")
      refute has_element?(view, ~s|#lead-#{lead.id} [data-role="confirm-store"]|)

      data = Repo.reload!(lead).data
      assert {data["city"], data["state"], data["confirmed_by"]} == {"Washington", "DC", admin.id}
    end

    test "Link to account: only confirmed, unlinked seats; says when there's no account yet", %{conn: conn} do
      lead = seat!(%{"confirmed_at" => "2026-10-14T12:00:00Z", "city" => "Washington", "state" => "DC"})
      {:ok, view, _html} = live(conn, ~p"/a/leads")

      html = view |> element(~s|#lead-#{lead.id} [data-role="link-seat"]|) |> render_click()
      assert html =~ "No account with this phone yet"

      owner = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> lead.phone})
      html = view |> element(~s|#lead-#{lead.id} [data-role="link-seat"]|) |> render_click()
      assert html =~ "Linked to their account."
      assert has_element?(view, "#lead-#{lead.id}", "confirmed · linked ✓")
      assert Repo.reload!(lead).data["user_id"] == owner.id
    end
  end
end
