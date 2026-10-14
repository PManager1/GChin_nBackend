defmodule UdoWeb.ContactLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    Udo.Mailer.reset_limits()
    on_exit(&SiteVariables.clear_cache/0)
    on_exit(&Udo.Mailer.reset_limits/0)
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
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    html = submit(view, %{"name" => " ", "reach" => "a@b.com", "message" => "Hi"})

    assert html =~ "Add your name."
    assert_no_email_sent()
  end

  test "sends the message to the site-variables notify email", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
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

  test "no notify email set: shows an error and sends nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/contact")

    html = submit(view, %{"name" => "Sam", "reach" => "sam@x.com", "message" => "Hi"})

    assert html =~ "Couldn&#39;t send right now."
    assert_no_email_sent()
  end

  test "filled honeypot looks sent but sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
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

  test "no notify email: sends to the sender Gmail, from the sender Gmail", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"sender_email" => "sender@gmail.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    submit(view, %{"name" => "Sam", "reach" => "sam@x.com", "message" => "Hi"})

    assert_email_sent(fn email ->
      assert email.to == [{"", "sender@gmail.com"}]
      assert email.from == {"", "sender@gmail.com"}
    end)
  end

  test "a phone number (not an email) gives no Reply-To", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/contact")

    submit(view, %{"name" => "Sam", "reach" => "(202) 555-0147", "message" => "Hi"})

    assert_email_sent(fn email -> assert email.reply_to == nil end)
  end

  test "4th message from one IP in 10 minutes is refused", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    conn = put_req_header(conn, "x-forwarded-for", "9.9.9.9")

    for _ <- 1..3 do
      {:ok, view, _html} = live(conn, ~p"/contact")
      submit(view, %{"name" => "Sam", "reach" => "sam@x.com", "message" => "Hi"})
      assert_email_sent()
    end

    {:ok, view, _html} = live(conn, ~p"/contact")
    html = submit(view, %{"name" => "Sam", "reach" => "sam@x.com", "message" => "Hi"})

    assert html =~ "Too many messages."
    assert_no_email_sent()
  end

  describe "Talk to Jay button" do
    test "is on the page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/contact")

      assert has_element?(view, "#cb-launch", "Talk to Jay")
      assert has_element?(view, "#cb-form")
      assert has_element?(view, ~s|#cb-phone[type="tel"][data-phone]|)
    end

    test "emails Jay a call-back request", %{conn: conn} do
      {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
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
      {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
      {:ok, view, _html} = live(conn, ~p"/contact")

      render_hook(view, "callback", %{"name" => "Sam", "phone" => "555-0147"})

      assert_reply(view, %{error: "Please enter a 10-digit phone number."})
      assert_no_email_sent()
    end

    test "no notify email set: replies with an error", %{conn: conn} do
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
      assert has_element?(view, ~s|#ttj-phone[type="tel"][data-phone]|)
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

  # The tag lives in root.html.heex, so every page gets it; /contact is just a public page.
  describe "Google Analytics tag" do
    test "is left out when no ID is set (dev and test)", %{conn: conn} do
      html = conn |> get(~p"/contact") |> html_response(200)
      refute html =~ "googletagmanager"
    end

    test "is added when the ID is set (prod)", %{conn: conn} do
      Application.put_env(:udo, :google_analytics_id, "G-TEST")
      on_exit(fn -> Application.delete_env(:udo, :google_analytics_id) end)

      html = conn |> get(~p"/contact") |> html_response(200)
      assert html =~ "googletagmanager.com/gtag/js?id=G-TEST"
      assert html =~ "gtag('config', 'G-TEST')"
    end
  end

  test "robots.txt keeps private pages out of Google", %{conn: conn} do
    body = conn |> get("/robots.txt") |> response(200)
    assert body =~ "Disallow: /a$\n"
    assert body =~ "Disallow: /a/\n"
    # A bare "Disallow: /a" would also hide /about from Google.
    refute body =~ ~r/^Disallow: \/a$/m
    assert body =~ "Disallow: /checkout"
    assert body =~ "Disallow: /gstore/"
    assert body =~ "Disallow: /store/"
  end
end
