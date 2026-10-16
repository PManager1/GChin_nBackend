defmodule UdoWeb.AdminLeadsLiveTest do
  use UdoWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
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

  test "restaurant claims show restaurant, zip, page and setup; same phone as a store claim gets the repeat badge",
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

    assert has_element?(view, "#lead-#{seat.id}", "Pho House · 20003 · /owner · setup not started")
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

  test "Add lead: shows an error, then saves and lists it with its note", %{conn: conn, admin: admin} do
    {:ok, view, _html} = live(conn, ~p"/a/leads")

    view |> element("#lead-new") |> render_click()
    assert has_element?(view, "#lead-form-title", "Add lead")

    html =
      view
      |> form("#lead-form", lead: %{name: "Pat", phone: "555", kind: "driver"})
      |> render_submit()

    assert html =~ "Phone must be 10 digits."
    assert has_element?(view, ~s|#lead-name[value="Pat"]|)

    html =
      view
      |> form("#lead-form", lead: %{name: "Pat", phone: "2025550199", kind: "driver", city: "Arlington", note: "Walked in"})
      |> render_submit()

    assert html =~ "Lead added."
    refute has_element?(view, "#lead-modal")

    lead = Repo.get_by!(Lead, source: "manual")
    assert %{name: "Pat", phone: "2025550199", kind: "driver"} = lead
    assert lead.data["added_by"] == admin.id
    assert has_element?(view, "#leads-open #lead-#{lead.id}", "Walked in")
    assert has_element?(view, "#lead-#{lead.id}", "added by hand")
    assert has_element?(view, "#lead-#{lead.id}", "Arlington")
  end

  test "Edit: prefilled, saves, keeps other data", %{conn: conn} do
    lead = lead!(%{name: "Sam"})
    {:ok, view, _html} = live(conn, ~p"/a/leads")

    view |> element("#lead-#{lead.id} button[data-role=edit]") |> render_click()
    assert has_element?(view, ~s|#lead-phone[value="(202) 555-0147"]|)

    html =
      view
      |> form("#lead-form", lead: %{name: "Sam Lee", kind: "restaurant", note: "Owns a cafe"})
      |> render_submit()

    assert html =~ "Lead saved."
    assert %{name: "Sam Lee", kind: "restaurant", phone: "2025550147", data: data} = Repo.get!(Lead, lead.id)
    assert data == %{"page" => "/contact", "text" => "sent", "note" => "Owns a cafe"}

    view |> element("#lead-#{lead.id} button[data-role=edit]") |> render_click()
    view |> element("#lead-form button", "Cancel") |> render_click()
    refute has_element?(view, "#lead-modal")
  end

  test "Edit shows the details a store claim has, plus city", %{conn: conn} do
    lead =
      lead!(%{source: "store_claim", kind: "restaurant", name: "Maria", data: %{"business" => "Tacos", "role" => "Owner"}})

    {:ok, view, _html} = live(conn, ~p"/a/leads")
    view |> element("#lead-#{lead.id} button[data-role=edit]") |> render_click()

    assert has_element?(view, ~s|#lead-business[value="Tacos"]|)
    assert has_element?(view, "#lead-address")
    assert has_element?(view, "#lead-city")
    refute has_element?(view, "#lead-menu_url")

    view |> form("#lead-form", lead: %{business: "Maria's Tacos", city: "Reston"}) |> render_submit()

    assert %{"business" => "Maria's Tacos", "role" => "Owner", "city" => "Reston"} = Repo.get!(Lead, lead.id).data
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

  describe "restaurant owners" do
    defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

    # An owner who finished setup on /merchant: waiting for approval.
    defp waiting_owner!(name \\ "Mama Lu's Kitchen", data \\ %{}) do
      phone = digits()
      user = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> phone})

      lead =
        lead!(%{
          source: "seat_claim",
          kind: "restaurant",
          name: "Lu Chen",
          phone: phone,
          data: Map.merge(%{"restaurant" => name, "zip" => "20002", "page" => "/claimstore", "role" => "Manager"}, data)
        })

      code = "LU-#{System.unique_integer([:positive])}"
      {:ok, brand} = Udo.Brands.create_owner_brand(user, lead, %{"street" => "412 H St NE", "code" => code, "terms" => "true"})
      {user, Repo.reload!(lead), brand}
    end

    test "Waiting for approval: newest first, with role, page, referral note and menu", %{conn: conn} do
      friend = user!()
      {_old_user, _lead, old} = waiting_owner!("Old Diner")
      Repo.update_all(from(b in Udo.Brands.Brand, where: b.id == ^old.id), set: [inserted_at: ~N[2026-01-01 00:00:00]])
      {user, lead, brand} = waiting_owner!("Mama Lu's Kitchen", %{"ref" => friend.referral_code})
      Udo.Leads.update_claim(lead, %{"menu_url" => "https://www.doordash.com/store/lu"})
      Repo.insert!(%Udo.Referrals.Referral{} |> Udo.Referrals.Referral.create_changeset(%{referrer_id: user!().id, referred_id: user.id, code_used: "X", referrer_role: :customer, referred_role: :customer, source: :link}))

      {:ok, view, html} = live(conn, ~p"/a/leads")

      assert has_element?(view, "#waiting-#{brand.id}", "Mama Lu's Kitchen")
      assert has_element?(view, "#waiting-#{brand.id}", "Manager")
      assert has_element?(view, "#waiting-#{brand.id}", "/claimstore")
      assert has_element?(view, "#waiting-#{brand.id}", "Menu received")
      assert has_element?(view, "#waiting-#{brand.id}", "Referral won't be recorded: already referred")
      assert has_element?(view, "#waiting-#{brand.id}", "412 H St NE · DC 20002")
      # Newest first.
      {newest, _} = :binary.match(html, "waiting-#{brand.id}")
      {oldest, _} = :binary.match(html, "waiting-#{old.id}")
      assert newest < oldest
    end

    test "Approve as a new brand: city, state and a changed code; then Go live", %{conn: conn} do
      {user, _lead, brand} = waiting_owner!()
      {:ok, view, _html} = live(conn, ~p"/a/leads")

      view |> element(~s|#waiting-#{brand.id} [data-role="approve"]|) |> render_click()
      assert has_element?(view, ~s|#approve-state[value="DC"]|)
      assert has_element?(view, ~s|#approve-code[value="#{user.referral_code}"]|)

      html = view |> form("#approve-form", %{city: "Washington", state: "DC", code: "LU-KITCHEN", attach_to: ""}) |> render_submit()
      assert html =~ "approved"
      refute has_element?(view, "#waiting-#{brand.id}")
      assert has_element?(view, "#owner-#{brand.id}", "Not live")
      assert Repo.reload!(user).referral_code == "LU-KITCHEN"

      view |> element(~s|#owner-#{brand.id} [data-role="go-live"]|) |> render_click()
      assert has_element?(view, "#owner-#{brand.id}", "Live")
      assert Repo.reload!(brand).is_active
    end

    test "the Approve screen lists similar brands, warns when one is live, shows both addresses", %{conn: conn} do
      {_user, lead, brand} = waiting_owner!("Ben's Pho House")

      existing =
        %Udo.Brands.Brand{}
        |> Udo.Brands.Brand.changeset(%{id: Udo.Brands.Brand.new_id(), name: "Ben's Pho", brand_type: "restaurant", is_active: true})
        |> Repo.insert!()

      %Udo.Brands.BrandLocation{}
      |> Udo.Brands.BrandLocation.changeset(%{id: Udo.Brands.Brand.new_id(), brand_id: existing.id, name: "Ben's Pho", address: "1 Old St", zip_code: "20002", is_active: true})
      |> Repo.insert!()

      {:ok, view, _html} = live(conn, ~p"/a/leads")
      view |> element(~s|#waiting-#{brand.id} [data-role="approve"]|) |> render_click()

      assert has_element?(view, "#similar-#{existing.id}", "This brand is already live")
      assert has_element?(view, "#similar-#{existing.id}", "1 Old St")
      assert has_element?(view, "#similar-#{existing.id}", "412 H St NE")
      assert has_element?(view, "#similar-#{existing.id}", "Only pick this after you've confirmed it on the call")

      view
      |> form("#approve-form", %{city: "Washington", state: "DC", attach_to: existing.id, "location_#{existing.id}": "keep"})
      |> render_submit()

      assert Repo.reload!(existing).owner_user_id
      refute Repo.get(Udo.Brands.Brand, brand.id)
      assert Repo.reload!(lead).data["brand_id"] == existing.id
    end

    test "Change owner: moves the brand and the code; says when there's no account", %{conn: conn} do
      {manager, _lead, brand} = waiting_owner!()
      {:ok, _} = Udo.Brands.approve_owner_brand(brand.id, nil, [])
      code = Repo.reload!(manager).referral_code
      {:ok, view, _html} = live(conn, ~p"/a/leads")

      view |> element(~s|#owner-#{brand.id} [data-role="change-owner"]|) |> render_click()
      assert has_element?(view, "#change-owner", "moves to the new owner")

      view |> form("#change-owner-form", %{phone: "202-555-0000"}) |> render_submit()
      assert has_element?(view, "#owner-error", "They need to log in once first.")

      real_phone = digits()
      real = Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> real_phone})
      view |> form("#change-owner-form", %{phone: real_phone}) |> render_submit()
      refute has_element?(view, "#change-owner")
      assert Repo.reload!(brand).owner_user_id == real.id
      assert Repo.reload!(real).referral_code == code
    end
  end
end
