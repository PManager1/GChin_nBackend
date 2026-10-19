defmodule UdoWeb.AdminSiteSettingsLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.{Repo, SiteVariables}

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)

    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin), admin: admin}
  end

  test "the Site Settings card on /a links to the page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a")

    assert html =~ "Site Settings"
    assert has_element?(view, ~s|a[href="/a/sitesettings"]|)
  end

  test "shows the three rows with the saved values", %{conn: conn} do
    {:ok, _} =
      SiteVariables.update(%{"company_name" => "Acme", "contact_email" => "help@acme.com"})

    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    assert has_element?(view, "#row-all-pages")
    assert has_element?(view, "#row-home-page")
    assert has_element?(view, "#row-contact-us")
    assert has_element?(view, ~s|input[name="v[company_name]"][value="Acme"]|)
    assert has_element?(view, ~s|input[name="v[contact_email]"][value="help@acme.com"]|)
  end

  test "Contact Us has the private notify + sender boxes and the password status", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"sender_email" => "sender@gmail.com"})
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    assert has_element?(view, ~s|#row-contact-us input[name="v[notify_email]"]|)
    assert has_element?(view, ~s|input[name="v[sender_email]"][value="sender@gmail.com"]|)
    # No password env var in tests: shows it's missing (never shows a password).
    assert has_element?(view, "#gmail-password-status", "App Password missing")
  end

  test "admin saves all fields", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    html =
      view
      |> form("#site-settings-form",
        v: %{company_name: "Acme", contact_phone: "555-123-4567", contact_email: "help@acme.com"}
      )
      |> render_submit()

    assert html =~ "Site settings saved."
    assert SiteVariables.company_name() == "Acme"

    assert SiteVariables.contact() == %{
             "contact_phone" => "555-123-4567",
             "contact_email" => "help@acme.com"
           }
  end

  test "both phone boxes get the shared dash formatter", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    for key <- ~w(contact_phone admin_phone) do
      assert has_element?(view, ~s|input[name="v[#{key}]"][data-phone][phx-hook="PhoneMask"]|)
    end

    refute has_element?(view, ~s|input[name="v[contact_email]"][data-phone]|)
  end

  test "the contact phone is saved with dashes, typed with or without them", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    view
    |> form("#site-settings-form", v: %{company_name: "Acme", contact_phone: "1 (555) 123 4567"})
    |> render_submit()

    assert SiteVariables.contact()["contact_phone"] == "555-123-4567"
  end

  test "bad values show errors and nothing is saved", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    html =
      view
      |> form("#site-settings-form",
        v: %{company_name: "Acme", contact_phone: "12", contact_email: "nope"}
      )
      |> render_submit()

    assert html =~ "enter a valid phone number"
    assert html =~ "enter a valid email"
    assert SiteVariables.company_name() == "BigShift"
  end

  test "Website Address saves, and a bad one shows the error in red", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")
    assert has_element?(view, ~s|input[name="v[site_domain]"]|)

    html =
      view
      |> form("#site-settings-form", v: %{company_name: "Acme", site_domain: "not a site"})
      |> render_submit()

    assert html =~ "enter a website address like bigshiftco.com"
    assert SiteVariables.site_domain() == UdoWeb.Endpoint.host()

    view
    |> form("#site-settings-form",
      v: %{company_name: "Acme", site_domain: "https://BigShiftCo.com/"}
    )
    |> render_submit()

    assert SiteVariables.site_domain() == "bigshiftco.com"
    assert has_element?(view, ~s|input[name="v[site_domain]"][value="bigshiftco.com"]|)
  end

  test "the company name is used in the browser tab title", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    html = conn |> get(~p"/about") |> html_response(200)

    assert html =~ ~s|property="og:site_name" content="Acme"|
    assert html =~ "Acme"
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/sitesettings")
  end

  describe "checkout switches" do
    test "Pause checkout asks first (held cards, days left), then shows a banner on /a; turning it back on clears it",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      assert render_click(view, "pause_ask") =~
               "order(s) with a held card will wait to be charged"

      refute Udo.Payments.Tax.paused?()

      render_click(view, "switch", %{"key" => "checkout_paused", "on" => "true"})
      assert Udo.Payments.Tax.paused?()

      {:ok, _admin, html} = live(conn, ~p"/a")
      assert html =~ "Checkout is paused since"

      render_click(view, "switch", %{"key" => "checkout_paused", "on" => "false"})
      refute Udo.Payments.Tax.paused?()
    end

    test "Also stop day-5 charges: off by default, its own switch", %{conn: conn} do
      refute Udo.Payments.Tax.day5_stopped?()
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      render_click(view, "switch", %{"key" => "day5_stopped", "on" => "true"})
      assert Udo.Payments.Tax.day5_stopped?()
      refute Udo.Payments.Tax.paused?()
    end

    test "a switch from someone who lost the admin role is refused in the handler", %{
      conn: conn,
      admin: admin
    } do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")
      Repo.get!(AdminProfile, admin.id) |> Ecto.Changeset.change(roles: []) |> Repo.update!()

      assert render_click(view, "switch", %{"key" => "checkout_paused", "on" => "true"}) =~
               "Admins only."

      refute Udo.Payments.Tax.paused?()
    end
  end

  test "Chat Functionality card saves the admin phone and hours", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    assert has_element?(view, "#row-chat-functionality input[name='v[admin_phone]'][phx-hook]")
    assert has_element?(view, "#row-chat-functionality input[name='v[callback_hours]']")

    html =
      view
      |> form("#site-settings-form", v: %{admin_phone: "5550001111", callback_hours: "9-21"})
      |> render_submit()

    assert html =~ "Site settings saved."
    assert SiteVariables.admin_phone() == "555-000-1111"
    assert SiteVariables.callback_hours() == "9-21"
  end

  describe "card order (↑/↓)" do
    defp order(view) do
      ~r/id="row-([a-z-]+)"/
      |> Regex.scan(render(view), capture: :all_but_first)
      |> List.flatten()
    end

    test "default order; first ↑ and last ↓ are off", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      assert order(view) == ~w(checkout all-pages home-page contact-us chat-functionality)
      assert has_element?(view, ~s|#row-checkout button[phx-value-dir="up"][disabled]|)

      assert has_element?(
               view,
               ~s|#row-chat-functionality button[phx-value-dir="down"][disabled]|
             )
    end

    test "moving a card saves the order for everyone", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      view |> element(~s|#row-chat-functionality button[phx-value-dir="up"]|) |> render_click()
      view |> element(~s|#row-checkout button[phx-value-dir="down"]|) |> render_click()

      expected = ~w(all-pages checkout home-page chat-functionality contact-us)
      assert order(view) == expected
      assert Udo.Personalize.get()["adminSiteSettings"]["rowOrder"] == expected

      # Another admin opening the page sees the same order.
      other = user!()
      Repo.insert!(%AdminProfile{id: other.id, roles: ["admin"]})
      {:ok, view2, _html} = live(login(build_conn(), other), ~p"/a/sitesettings")
      assert order(view2) == expected
    end

    test "typed but unsaved text survives a move", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      view |> form("#site-settings-form", v: %{company_name: "Typed Co"}) |> render_change()
      view |> element(~s|#row-all-pages button[phx-value-dir="down"]|) |> render_click()

      assert has_element?(view, ~s|input[name="v[company_name]"][value="Typed Co"]|)
    end
  end

  describe "Talk to Jay pages dropdown" do
    test "lists the site pages (not admin) and saves the pick", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

      box = ~s|#row-chat-functionality input[type="checkbox"][name="v[talk_to_jay_pages][]"]|
      assert has_element?(view, box <> ~s|[value="/contact"][checked]|)
      assert has_element?(view, box <> ~s|[value="/owner"]|)
      assert has_element?(view, box <> ~s|[value="/store/:id"]|)
      refute has_element?(view, box <> ~s|[value="/a"]|)
      assert render(view) =~ "1 page selected"

      html =
        view
        |> form("#site-settings-form", v: %{talk_to_jay_pages: ["", "/owner", "/store/:id"]})
        |> render_submit()

      assert html =~ "Site settings saved."
      assert html =~ "2 pages selected"
      assert SiteVariables.talk_to_jay_pages() == ["/owner", "/store/:id"]
    end
  end

  test "Save is at the top right and at the bottom", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    assert has_element?(view, "#site-settings-form #save-top[type=submit]", "Save site settings")

    assert has_element?(
             view,
             "#site-settings-form #save-bottom[type=submit]",
             "Save site settings"
           )
  end

  test "Content card: add rows, save name => value, remove a row", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"content" => %{"0" => %{"name" => "old", "value" => "x"}}})
    {:ok, view, _html} = live(conn, ~p"/a/sitesettings")

    assert has_element?(view, "#row-content")
    assert has_element?(view, ~s|input[name="v[content][0][name]"][value="old"]|)

    view |> element("#content-add") |> render_click()
    assert has_element?(view, ~s|input[name="v[content][1][name]"]|)

    html =
      view
      |> form("#site-settings-form",
        v: %{
          content: %{"0" => %{name: "old", value: "x"}, "1" => %{name: "tagline", value: "Hi"}}
        }
      )
      |> render_submit()

    assert html =~ "Site settings saved."
    assert SiteVariables.content() == %{"old" => "x", "tagline" => "Hi"}

    # Rows show sorted by name: old (0), tagline (1). Remove "old".
    view |> element(~s|#content-row-0 button|) |> render_click()
    view |> form("#site-settings-form") |> render_submit()
    assert SiteVariables.content() == %{"tagline" => "Hi"}
  end
end
