defmodule UdoWeb.ContactLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "shows placeholders first, then the phone and email", %{conn: conn} do
    {:ok, _} =
      SiteVariables.update(%{
        "contact_phone" => "(555) 123-4567",
        "contact_email" => "help@acme.com"
      })

    # First HTML the browser gets: the page, with grey placeholders.
    html = conn |> get(~p"/contact") |> html_response(200)
    assert html =~ "contact-loading"
    refute html =~ "help@acme.com"

    {:ok, view, _html} = live(conn, ~p"/contact")
    html = render_async(view)

    assert html =~ ~s|href="tel:5551234567"|
    assert html =~ ~s|href="mailto:help@acme.com"|
    refute has_element?(view, "#contact-loading")
  end

  test "empty values are hidden", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/contact")
    html = render_async(view)

    refute html =~ "tel:"
    refute html =~ "mailto:"
  end

  test "shows the new design and skips the layout padding", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/contact")

    assert html =~ "Talk to a"
    assert has_element?(view, "#contact-page")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "missing name shows an error and sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"contact_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    html = submit(view, %{"name" => " ", "reach" => "a@b.com", "message" => "Hi"})

    assert html =~ "Add your name."
    assert_no_email_sent()
  end

  test "sends the message to the site-variables contact email", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"contact_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    view |> element("button[phx-value-role='Driver']") |> render_click()

    html =
      submit(view, %{"name" => "Sam Lee", "reach" => "sam@x.com", "message" => "Can I drive?"})

    assert html =~ "Thanks, Sam."
    assert html =~ "sam@x.com"

    assert_email_sent(fn email ->
      assert email.to == [{"", "help@acme.com"}]
      assert email.reply_to == {"", "sam@x.com"}
      assert email.subject =~ "Driver"
      assert email.text_body =~ "Sam Lee"
      assert email.text_body =~ "Can I drive?"
    end)
  end

  test "no contact email set: shows an error and sends nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/contact")

    html = submit(view, %{"name" => "Sam", "reach" => "sam@x.com", "message" => "Hi"})

    assert html =~ "Couldn&#39;t send right now."
    assert_no_email_sent()
  end

  test "filled honeypot looks sent but sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"contact_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    html =
      submit(view, %{
        "name" => "Bot",
        "reach" => "bot@x.com",
        "message" => "Buy",
        "website" => "spam.com"
      })

    assert html =~ "Thanks, Bot."
    assert_no_email_sent()
  end

  describe "Talk to Jay button" do
    test "is on the page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/contact")

      assert has_element?(view, "#cb-launch", "Talk to Jay")
      assert has_element?(view, "#cb-form")
    end

    test "emails Jay a call-back request", %{conn: conn} do
      {:ok, _} = SiteVariables.update(%{"contact_email" => "help@acme.com"})
      {:ok, view, _html} = live(conn, ~p"/contact")

      render_hook(view, "callback", %{"name" => "Sam Lee", "phone" => "(202) 555-0147"})

      assert_reply(view, %{ok: true})

      assert_email_sent(fn email ->
        assert email.to == [{"", "help@acme.com"}]
        assert email.subject =~ "Call request: Sam Lee"
        assert email.text_body =~ "(202) 555-0147"
      end)
    end

    test "a short phone number is refused and sends nothing", %{conn: conn} do
      {:ok, _} = SiteVariables.update(%{"contact_email" => "help@acme.com"})
      {:ok, view, _html} = live(conn, ~p"/contact")

      render_hook(view, "callback", %{"name" => "Sam", "phone" => "555-0147"})

      assert_reply(view, %{error: "Please enter a 10-digit phone number."})
      assert_no_email_sent()
    end

    test "no contact email set: replies with an error", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/contact")

      render_hook(view, "callback", %{"name" => "Sam", "phone" => "2025550147"})

      assert_reply(view, %{error: "Couldn't send right now." <> _})
    end
  end

  defp submit(view, fields) do
    view |> form("#contact-form", contact: fields) |> render_submit()
  end

  describe "Talk to Jay widget" do
    setup do
      Udo.Leads.reset_limits()
      on_exit(&Udo.Leads.reset_limits/0)
    end

    test "shows when an admin phone is set, hidden without one", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/contact")
      refute has_element?(view, "#talk-to-jay")

      {:ok, _} =
        SiteVariables.update(%{"admin_phone" => "(555) 000-1111", "callback_hours" => "9-21"})

      {:ok, view, _html} = live(conn, ~p"/contact")

      assert has_element?(view, ~s|#talk-to-jay[data-kind="other"][data-hours="9-21"]|)
      assert has_element?(view, "#ttj-form")
      assert has_element?(view, ~s|#ttj-website[tabindex="-1"][autocomplete="off"]|)
      # The admin phone itself is never on the page.
      refute render(view) =~ "000-1111"
    end

    test "capped: call/email fallback instead of the form", %{conn: conn} do
      {:ok, _} =
        SiteVariables.update(%{
          "admin_phone" => "(555) 000-1111",
          "contact_phone" => "(555) 123-4567",
          "contact_email" => "help@acme.com"
        })

      hour = div(System.system_time(:millisecond), 60 * 60_000)
      :ets.insert(:talk_to_jay_limits, {{:hour, hour}, 30})

      {:ok, view, _html} = live(conn, ~p"/contact")

      assert has_element?(view, "#ttj-fallback a[href='tel:5551234567']")
      assert has_element?(view, "#ttj-fallback a[href='mailto:help@acme.com']")
      refute has_element?(view, "#ttj-form")
    end
  end

  describe "Talk to Jay on the picked pages only" do
    setup do
      Udo.Leads.reset_limits()
      on_exit(&Udo.Leads.reset_limits/0)
      {:ok, _} = SiteVariables.update(%{"admin_phone" => "(555) 000-1111"})
      :ok
    end

    test "shows on picked pages, with the page's kind; hidden elsewhere", %{conn: conn} do
      {:ok, _} = SiteVariables.update(%{"talk_to_jay_pages" => ["/owner", "/about"]})

      {:ok, view, _html} = live(conn, ~p"/owner")
      assert has_element?(view, ~s|#talk-to-jay[data-kind="restaurant"]|)

      {:ok, view, _html} = live(conn, ~p"/about")
      assert has_element?(view, ~s|#talk-to-jay[data-kind="other"]|)

      {:ok, view, _html} = live(conn, ~p"/contact")
      refute has_element?(view, "#talk-to-jay")
    end

    test "nothing picked: hidden everywhere", %{conn: conn} do
      {:ok, _} = SiteVariables.update(%{"talk_to_jay_pages" => [""]})
      {:ok, view, _html} = live(conn, ~p"/contact")
      refute has_element?(view, "#talk-to-jay")
    end
  end
end
