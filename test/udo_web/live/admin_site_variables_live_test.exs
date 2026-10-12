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
    {:ok, conn: login(conn, admin), admin: admin}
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

  describe "checkout switches" do
    test "Pause checkout asks first (held cards, days left), then shows a banner on /admin; turning it back on clears it",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

      assert render_click(view, "pause_ask") =~
               "order(s) with a held card will wait to be charged"

      refute Udo.Payments.Tax.paused?()

      render_click(view, "switch", %{"key" => "checkout_paused", "on" => "true"})
      assert Udo.Payments.Tax.paused?()

      {:ok, _admin, html} = live(conn, ~p"/admin")
      assert html =~ "Checkout is paused since"

      render_click(view, "switch", %{"key" => "checkout_paused", "on" => "false"})
      refute Udo.Payments.Tax.paused?()
    end

    test "Also stop day-5 charges: off by default, its own switch", %{conn: conn} do
      refute Udo.Payments.Tax.day5_stopped?()
      {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

      render_click(view, "switch", %{"key" => "day5_stopped", "on" => "true"})
      assert Udo.Payments.Tax.day5_stopped?()
      refute Udo.Payments.Tax.paused?()
    end

    test "a switch from someone who lost the admin role is refused in the handler", %{
      conn: conn,
      admin: admin
    } do
      {:ok, view, _html} = live(conn, ~p"/admin/site-variables")
      Repo.get!(AdminProfile, admin.id) |> Ecto.Changeset.change(roles: []) |> Repo.update!()

      assert render_click(view, "switch", %{"key" => "checkout_paused", "on" => "true"}) =~
               "Admins only."

      refute Udo.Payments.Tax.paused?()
    end
  end

  test "Chat Functionality card saves the admin phone and hours", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/site-variables")

    assert has_element?(view, "#row-chat-functionality input[name='v[admin_phone]'][phx-hook]")
    assert has_element?(view, "#row-chat-functionality input[name='v[callback_hours]']")

    html =
      view
      |> form("#site-variables-form", v: %{admin_phone: "5550001111", callback_hours: "9-21"})
      |> render_submit()

    assert html =~ "Site variables saved."
    assert SiteVariables.admin_phone() == "555-000-1111"
    assert SiteVariables.callback_hours() == "9-21"
  end
end
