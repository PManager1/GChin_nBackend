defmodule UdoWeb.ClaimStoreLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  import Udo.ZoneFixtures, only: [stub_google: 1, details_body: 3, white_house: 0]

  alias Udo.{Lead, Repo, SiteVariables}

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
    Udo.Leads.reset_limits()
    on_exit(&SiteVariables.clear_cache/0)
    on_exit(&Udo.Mailer.reset_limits/0)
    on_exit(&Udo.Leads.reset_limits/0)
  end

  test "the phone box gets the shared dash formatter", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    assert has_element?(view, ~s|#fPhone[type="tel"][data-phone][phx-hook="PhoneMask"]|)
  end

  test "logo goes to the home page and matches /owner", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    assert has_element?(view, ~s|#claim-page header a[href="/"] span.text-o-accentink|)
  end

  test "shows the design and skips the layout padding", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/claimstore")

    assert html =~ "Claim your"
    assert has_element?(view, "#claim-page")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "progress bar shows 90% on the form and 100% once sent", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    assert has_element?(view, ~s|#claim-progress[aria-valuenow="90"]|)

    submit(view, @good)

    assert has_element?(view, ~s|#claim-progress[aria-valuenow="100"]|)
  end

  test "?ref= prefills the referral code in capitals", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/claimstore?ref=joes-pizza")

    assert has_element?(view, ~s|#fRef[value="JOES-PIZZA"]|)
  end

  test "a bad phone shows an error and sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    html = submit(view, %{@good | "phone" => "555-01"})

    assert html =~ "Add a phone number with area code."
    assert_no_email_sent()
  end

  test "terms not accepted shows an error and sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    html = submit(view, %{@good | "terms" => "false"})

    assert html =~ "Accept the merchant terms to continue."
    assert_no_email_sent()
  end

  test "emails the claim to the site-variables notify email", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/claimstore")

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

    assert [lead] = Repo.all(Lead)
    assert %{source: "store_claim", kind: "restaurant", name: "Maria Lopez", phone: "2025550100"} = lead
    assert %{"business" => "Maria's Tacos", "role" => "Manager", "ref" => "ABC1"} = lead.data
  end

  test "no notify email set: the claim is still saved as a lead and shows sent", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    html = submit(view, @good)

    assert html =~ "Claim received, Maria."
    assert_no_email_sent()
    assert [%{source: "store_claim"}] = Repo.all(Lead)
  end

  test "4th claim from one IP in 10 minutes is refused", %{conn: conn} do
    for _ <- 1..3 do
      {:ok, view, _html} = live(conn, ~p"/claimstore")
      assert submit(view, @good) =~ "Claim received, Maria."
    end

    {:ok, view, _html} = live(conn, ~p"/claimstore")
    assert submit(view, @good) =~ "Too many messages."
    assert Repo.aggregate(Lead, :count) == 3
  end

  test "filled honeypot looks sent but sends nothing", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "help@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    html = submit(view, Map.put(@good, "website", "spam.com"))

    assert html =~ "Claim received, Maria."
    assert_no_email_sent()
    assert Repo.aggregate(Lead, :count) == 0
  end

  test "merchant terms: full text, site-settings name and email, no blanks left", %{conn: conn} do
    {:ok, _} =
      SiteVariables.update(%{"company_name" => "Acme Eats", "contact_email" => "hi@acme.com"})

    {:ok, _view, html} = live(conn, ~p"/merchant-terms")

    assert html =~ "Version draft"
    assert html =~ "12. Disputes and General Terms"
    assert html =~ "on Acme Eats"
    assert html =~ ~s|href="mailto:hi@acme.com"|
    refute html =~ ~r/\[[A-Z][A-Za-z %]+\]/
  end

  test "merchant terms: no contact email set links to the Contact page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/claimstore")

    assert has_element?(view, ~s|#terms-modal a[href="/contact"]|, "our Contact page")
  end

  describe "business address suggestions (Google, from the server)" do
    test "3+ letters shows suggestions; fewer asks Google nothing", %{conn: conn} do
      stub_google(%{
        "autocomplete" => fn _ ->
          %{"status" => "OK", "predictions" => [%{"description" => "1600 Pennsylvania Ave NW, Washington, DC, USA", "place_id" => "wh"}]}
        end
      })

      {:ok, view, _html} = live(conn, ~p"/claimstore")

      type_address(view, "16")
      refute_received {:google_called, "autocomplete", _}
      refute has_element?(view, "#addr-suggest")

      type_address(view, "1600 Penn")
      assert_received {:google_called, "autocomplete", %{"input" => "1600 Penn"}}
      assert has_element?(view, "#addr-suggest button[phx-value-place_id='wh']", "1600 Pennsylvania Ave NW")
    end

    test "picking one fills the box and the lead gets the map point", %{conn: conn} do
      stub_google(%{
        "autocomplete" => fn _ ->
          %{"status" => "OK", "predictions" => [%{"description" => "1600 Pennsylvania Ave NW, Washington, DC, USA", "place_id" => "wh"}]}
        end,
        "details" => fn _ -> details_body(white_house(), "Washington", "20500") end
      })

      {:ok, view, _html} = live(conn, ~p"/claimstore")
      type_address(view, "1600 Penn")
      view |> element("#addr-suggest button[phx-value-place_id='wh']") |> render_click()

      refute has_element?(view, "#addr-suggest")
      # Google's full address replaces what was typed.
      assert has_element?(view, ~s|#fAddr[value="Somewhere, Washington, 20500"]|)

      submit(view, %{@good | "address" => "Somewhere, Washington, 20500"})

      assert [lead] = Repo.all(Lead)

      assert %{"lat" => 38.8977, "lng" => -77.0365, "zip" => "20500", "city" => "Washington", "place_id" => "wh"} =
               lead.data
    end

    test "Google down: no list, and a typed address still goes through", %{conn: conn} do
      stub_google(%{"autocomplete" => fn _ -> :timeout end})

      {:ok, view, _html} = live(conn, ~p"/claimstore")
      type_address(view, "1 Main St")
      refute has_element?(view, "#addr-suggest")

      assert submit(view, @good) =~ "Claim received, Maria."
      assert [%{data: data}] = Repo.all(Lead)
      refute Map.has_key?(data, "lat")
    end
  end

  defp type_address(view, text) do
    view
    |> form("#claim-form", claim: %{@good | "address" => text})
    |> render_change(%{"_target" => ["claim", "address"]})
  end

  defp submit(view, fields) do
    view |> form("#claim-form", claim: fields) |> render_submit()
  end
end
