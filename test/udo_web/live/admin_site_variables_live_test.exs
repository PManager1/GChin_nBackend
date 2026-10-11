defmodule UdoWeb.AdminSiteVariablesLiveTest do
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
    {:ok, conn: login(conn, admin)}
  end

  test "the Site Variables card on /admin links to the page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin")

    assert html =~ "Site Variables"
    assert has_element?(view, ~s|a[href="/admin/site-variables"]|)
  end

  test "shows the three rows with the saved values", %{conn: conn} do
    {:ok, _} =
      SiteVariables.update(%{"company_name" => "Acme", "contact_email" => "help@acme.com"})

    {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

    assert has_element?(view, "#row-all-pages")
    assert has_element?(view, "#row-home-page")
    assert has_element?(view, "#row-contact-us")
    assert has_element?(view, ~s|input[name="v[company_name]"][value="Acme"]|)
    assert has_element?(view, ~s|input[name="v[contact_email]"][value="help@acme.com"]|)
  end

  test "admin saves all fields", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

    html =
      view
      |> form("#site-variables-form",
        v: %{company_name: "Acme", contact_phone: "555-123-4567", contact_email: "help@acme.com"}
      )
      |> render_submit()

    assert html =~ "Site variables saved."
    assert SiteVariables.company_name() == "Acme"

    assert SiteVariables.contact() == %{
             "contact_phone" => "555-123-4567",
             "contact_email" => "help@acme.com"
           }
  end

  test "bad values show errors and nothing is saved", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

    html =
      view
      |> form("#site-variables-form",
        v: %{company_name: "Acme", contact_phone: "12", contact_email: "nope"}
      )
      |> render_submit()

    assert html =~ "enter a valid phone number"
    assert html =~ "enter a valid email"
    assert SiteVariables.company_name() == "U-DO"
  end

  test "the company name is used in the browser tab title", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    html = conn |> get(~p"/about") |> html_response(200)

    assert html =~ ~s|property="og:site_name" content="Acme"|
    assert html =~ "Acme"
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/site-variables")
  end
end
