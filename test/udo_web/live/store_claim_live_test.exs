defmodule UdoWeb.StoreClaimLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Udo.SiteVariables

  @good %{
    "name" => "Maria Lopez",
    "phone" => "(202) 555-0100",
    "email" => "maria@tacos.com",
    "business" => "Maria's Tacos",
    "address" => "1 Main St, Washington, DC 20001",
    "ref" => "",
    "terms" => "true"
  }

  setup do
    SiteVariables.clear_cache()
    Udo.Mailer.reset_limits()
    on_exit(&SiteVariables.clear_cache/0)
    on_exit(&Udo.Mailer.reset_limits/0)
  end

  test "the phone box gets the shared dash formatter", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    assert has_element?(view, ~s|#fPhone[type="tel"][data-phone][phx-hook="PhoneMask"]|)
  end

  test "shows the design and skips the layout padding", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/storeclaim")

    assert html =~ "Claim your"
    assert has_element?(view, "#claim-page")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "progress bar shows 90% on the form and 100% once sent", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    assert has_element?(view, ~s|#claim-progress[aria-valuenow="90"]|)

    submit(view, @good)

    assert has_element?(view, ~s|#claim-progress[aria-valuenow="100"]|)
  end

  test "?ref= prefills the referral code in capitals", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/storeclaim?ref=joes-pizza")

    assert has_element?(view, ~s|#fRef[value="JOES-PIZZA"]|)
  end

  test "a bad phone shows an error and sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    html = submit(view, %{@good | "phone" => "555-01"})

    assert html =~ "Add a phone number with area code."
    assert_no_email_sent()
  end

  test "terms not accepted shows an error and sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    html = submit(view, %{@good | "terms" => "false"})

    assert html =~ "Accept the merchant terms to continue."
    assert_no_email_sent()
  end

  test "emails the claim to the site-variables notify email", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    view |> element("button[phx-value-role='Manager']") |> render_click()
    html = submit(view, %{@good | "ref" => "abc1"})

    assert html =~ "Claim received, Maria."
    assert html =~ "maria@tacos.com"
    assert html =~ "pending verification"

    assert_email_sent(fn email ->
      assert email.to == [{"", "help@acme.com"}]
      assert email.reply_to == {"", "maria@tacos.com"}
      assert email.subject =~ "Manager"
      assert email.text_body =~ "(202) 555-0100"
      assert email.text_body =~ "Referral code: ABC1"
    end)
  end

  test "no notify email set: shows an error and sends nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    html = submit(view, @good)

    assert html =~ "Couldn&#39;t send right now."
    assert_no_email_sent()
  end

  test "filled honeypot looks sent but sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/storeclaim")

    html = submit(view, Map.put(@good, "website", "spam.com"))

    assert html =~ "Claim received, Maria."
    assert_no_email_sent()
  end

  defp submit(view, fields) do
    view |> form("#claim-form", claim: fields) |> render_submit()
  end
end
