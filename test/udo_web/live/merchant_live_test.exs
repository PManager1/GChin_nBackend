defmodule UdoWeb.MerchantLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    Udo.SiteVariables.clear_cache()
    on_exit(fn -> Udo.SiteVariables.clear_cache() end)
  end

  test "GET /merchant shows the merchant home", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/merchant")

    assert html =~ "Ben&#39;s Pho House"
    assert html =~ "Mockup · names, counts and numbers are sample data"
    assert html =~ "Lock your founding seat."
    # Same savings math as /how: 20 orders a day, $30, 30% → $4,763 a month.
    assert has_element?(view, "#savingsHas", "$4,763")
    assert has_element?(view, "#savingsHas", "$57,159")
    assert has_element?(view, "#savingsHas", "+$7.83")
    assert has_element?(view, "#stepsDone", "1")
    assert has_element?(view, ~s|#merchant-page[phx-hook]|)
  end

  test "savings math matches /how" do
    s = UdoWeb.MerchantLive.savings(%{orders: 20, avg: 30, rate: 30}, %{count: 6, avg: 30})
    assert Float.round(s.per_order, 2) == 7.83
    assert round(s.monthly) == 4763
    assert round(s.kept) == 47
  end

  test "preview switch hides the savings and shows the calculator link", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    view |> element("#tEstimate") |> render_click()
    refute has_element?(view, "#savingsHas")
    assert has_element?(view, "#savingsEmpty", "How much are the big apps keeping?")
  end

  test "importing a menu link marks the menu step done", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    assert has_element?(view, "#menuChip", "Not done")
    view |> form("#menuLinkForm", %{menu_link: "https://www.doordash.com/store/x"}) |> render_submit()
    assert has_element?(view, "#menuChip", "Done")
    assert has_element?(view, "#menuDone", "42 items")
    assert has_element?(view, "#stepsDone", "2")
  end

  test "send reminder marks the driver as reminded", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/merchant")

    view |> element(~s|button[phx-value-name="Sam O."]|) |> render_click()
    assert has_element?(view, ~s|button[phx-value-name="Sam O."][disabled]|, "Reminder sent")
    assert has_element?(view, ~s|button[phx-value-name="Priya N."]|, "Send reminder")
  end

  describe "driver card" do
    test "the page shows a real QR and a PDF download link", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/merchant")

      assert has_element?(view, ~s|a#cardPdf[href="/merchant/card.pdf"][download]|)
      assert has_element?(view, "#qr svg")
      refute has_element?(view, "canvas#qr")
      assert html =~ "bigshiftco.com/d/K7P2"
      assert html =~ "the last scan before they start driving counts"
    end

    test "the link always points at the live site, never localhost" do
      assert UdoWeb.MerchantLive.driver_url() == "https://bigshiftco.com/d/K7P2"
    end

    test "GET /merchant/card.pdf downloads a valid one-page PDF", %{conn: conn} do
      conn = get(conn, ~p"/merchant/card.pdf")
      pdf = response(conn, 200)

      assert get_resp_header(conn, "content-type") |> hd() =~ "application/pdf"
      assert get_resp_header(conn, "content-disposition") |> hd() =~ ~s(attachment; filename="driver-card-K7P2.pdf")
      assert get_resp_header(conn, "cache-control") |> hd() =~ "private"

      assert String.starts_with?(pdf, "%PDF-")
      assert String.ends_with?(pdf, "%%EOF\n")
      assert pdf =~ "/MediaBox [0 0 612 792]"
      for text <- ["(BigShift)", "K7P2", "Ben's Pho House", "Actual size"], do: assert(pdf =~ text)
      # The QR is drawn as black boxes, not left out.
      assert pdf =~ " re\n"
      # One big card on the page, not two side by side.
      assert length(String.split(pdf, "(BigShift)")) == 2
      assert pdf =~ "q 1.60 0 0 1.60 "

      # Every xref offset points at the start of its object (catches a broken hand-written PDF).
      [_, xref_at] = Regex.run(~r/startxref\n(\d+)\n%%EOF/, pdf)
      xref = binary_part(pdf, String.to_integer(xref_at), byte_size(pdf) - String.to_integer(xref_at))
      offsets = Regex.scan(~r/^(\d{10}) 00000 n $/m, xref, capture: :all_but_first) |> List.flatten()
      assert length(offsets) == 6

      for {offset, i} <- Enum.with_index(offsets, 1) do
        assert binary_part(pdf, String.to_integer(offset), byte_size("#{i} 0 obj")) == "#{i} 0 obj"
      end
    end
  end

  describe "order direct slips" do
    test "the page shows the slips download next to the driver card", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/merchant")
      assert has_element?(view, ~s|a#slipsPdf[href="/merchant/slips.pdf"][download]|, "Order direct slips (PDF)")
    end

    test "the QR goes to the live site's home page, never localhost" do
      assert UdoWeb.MerchantLive.home_url() == "https://bigshiftco.com/"
    end

    test "GET /merchant/slips.pdf downloads 8 slips with the company name from site variables", %{conn: conn} do
      {:ok, _} = Udo.SiteVariables.update(%{"company_name" => "Acme"})
      conn = get(conn, ~p"/merchant/slips.pdf")
      pdf = response(conn, 200)

      assert get_resp_header(conn, "content-type") |> hd() =~ "application/pdf"
      assert get_resp_header(conn, "content-disposition") |> hd() =~ ~s(attachment; filename="order-direct-slips-K7P2.pdf")
      assert get_resp_header(conn, "cache-control") |> hd() =~ "private"

      assert String.starts_with?(pdf, "%PDF-")
      assert pdf =~ "/MediaBox [0 0 612 792]"
      for text <- ["Ben's Pho House", "(Order direct)", "(next time.)", "(Acme)", "bigshiftco.com", "Actual size"], do: assert(pdf =~ text)
      refute pdf =~ "(BigShift)"
      # 8 slips on the page.
      assert length(String.split(pdf, "(Order direct)")) == 9

      [_, xref_at] = Regex.run(~r/startxref\n(\d+)\n%%EOF/, pdf)
      xref = binary_part(pdf, String.to_integer(xref_at), byte_size(pdf) - String.to_integer(xref_at))
      offsets = Regex.scan(~r/^(\d{10}) 00000 n $/m, xref, capture: :all_but_first) |> List.flatten()
      assert length(offsets) == 6

      for {offset, i} <- Enum.with_index(offsets, 1) do
        assert binary_part(pdf, String.to_integer(offset), byte_size("#{i} 0 obj")) == "#{i} 0 obj"
      end
    end
  end

  describe "a real owner" do
    defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

    defp login(conn, phone) do
      user = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> phone})
      {init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)}), user}
    end

    defp claim!(phone, data \\ %{}) do
      Udo.Repo.insert!(%Udo.Lead{
        source: "seat_claim",
        kind: "restaurant",
        name: "Lu Chen",
        phone: phone,
        data: Map.merge(%{"restaurant" => "Mama Lu's Kitchen", "zip" => "20002", "page" => "/owner"}, data)
      })
    end

    @setup %{"street" => "412 H St NE", "suite" => "", "code" => "LU-KITCHEN", "terms" => "true"}

    # Logged in, setup finished (waiting for Jay), optionally approved.
    defp owner!(conn, approved? \\ false) do
      phone = digits()
      {conn, user} = login(conn, phone)
      lead = claim!(phone)
      {:ok, brand} = Udo.Brands.create_owner_brand(user, lead, @setup)
      if approved?, do: {:ok, _} = Udo.Brands.approve_owner_brand(brand.id, nil, city: "Washington", state: "DC")
      {conn, user, Udo.Repo.reload!(lead), brand}
    end

    test "logged out: the sample store, no edit button, no setup box", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/merchant")
      refute has_element?(view, "#editStore")
      refute has_element?(view, "#merchant-setup")
      refute has_element?(view, "#ownerState")
      assert has_element?(view, "#cardPdf")
    end

    test "?claim=: the setup box asks to confirm the phone; the number can be fixed", %{conn: conn} do
      lead = claim!(digits())
      {:ok, view, _html} = live(conn, ~p"/merchant?claim=#{Udo.Leads.claim_token(lead)}")

      assert has_element?(view, "#setupTitle", "Hi Lu, let's set up Mama Lu's Kitchen")
      assert has_element?(view, "#setupPhoneNumber", Udo.Leads.format_phone(lead.phone))
      assert has_element?(view, "#sendCode", "Text me a code")

      view |> element("#editPhone") |> render_click()
      view |> form("#phoneForm", %{phone: "202-555-0177"}) |> render_submit()
      assert has_element?(view, "#setupPhoneNumber", "(202) 555-0177")
      assert Udo.Repo.reload!(lead).phone == "2025550177"
    end

    test "a bad or old link shows no box; a used link only works for its own phone", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/merchant?claim=nope")
      refute has_element?(view, "#merchant-setup")

      lead = claim!(digits(), %{"phone_verified_at" => "2026-10-15T12:00:00Z"})
      {:ok, view, _html} = live(conn, ~p"/merchant?claim=#{Udo.Leads.claim_token(lead)}")
      refute has_element?(view, "#merchant-setup")
    end

    test "signed in with another phone: says so, with Switch account", %{conn: conn} do
      lead = claim!(digits())
      {conn, _user} = login(conn, digits())

      {:ok, view, _html} = live(conn, ~p"/merchant?claim=#{Udo.Leads.claim_token(lead)}")
      assert has_element?(view, "#setupOther", "This claim is for")
      assert has_element?(view, ~s|#switchAccount input[name="_method"][value="delete"]|)
    end

    test "logged in with the claim's phone, no link needed: step 2 makes the brand", %{conn: conn} do
      phone = digits()
      {conn, user} = login(conn, phone)
      claim!(phone, %{"street" => "412 H St NE"})

      {:ok, view, _html} = live(conn, ~p"/merchant")
      assert has_element?(view, "#setupStore")
      # The address came with the claim: shown, not asked again. The zip is known too.
      assert has_element?(view, "#setupAddress", "412 H St NE · 20002")
      refute has_element?(view, "#setupStreet")
      refute has_element?(view, "#setupZip")
      # The code box starts with the first short suggestion from the restaurant's name.
      assert has_element?(view, ~s|#setupCode[value="MAMA"]|)

      # Terms are required.
      view |> form("#setupStore", store: %{street: "412 H St NE", code: "LU-KITCHEN", terms: "false"}) |> render_submit()
      assert has_element?(view, "#setupError", "Accept the merchant terms")

      view |> form("#setupStore", store: %{street: "412 H St NE", code: "LU-KITCHEN", terms: "true"}) |> render_submit()
      refute has_element?(view, "#merchant-setup")
      assert has_element?(view, ~s|#ownerState[data-state="waiting"]|, "Jay will call you")
      assert Udo.Brands.owned_brand(user).name == "Mama Lu's Kitchen"
      assert Udo.Repo.reload!(user).referral_code == "LU-KITCHEN"
    end

    test "a taken code is flagged in step 2", %{conn: conn} do
      {:ok, _} = Udo.Referrals.change_code(Udo.ChatFixtures.user!(), "LU-TAKEN", admin: true)
      phone = digits()
      {conn, _user} = login(conn, phone)
      claim!(phone)

      {:ok, view, _html} = live(conn, ~p"/merchant")

      view
      |> form("#setupStore", store: %{street: "1 Main St", code: "lu-taken", terms: "true"})
      |> render_change(%{"_target" => ["store", "code"]})

      assert has_element?(view, "#setupCodeMsg", "That code is already taken.")
    end

    test "waiting for approval: their store, the menu step, no card and no invite link", %{conn: conn} do
      {conn, _user, _lead, _brand} = owner!(conn)

      {:ok, view, html} = live(conn, ~p"/merchant")
      assert html =~ "Mama Lu&#39;s Kitchen"
      assert has_element?(view, ~s|#ownerState[data-state="waiting"]|)
      assert has_element?(view, "#editStore")
      assert has_element?(view, "#menuTodo")
      assert has_element?(view, "#cardLocked", "unlocks once Jay approves")
      refute has_element?(view, "#cardPdf")
      refute has_element?(view, "#slipsPdf")
      refute has_element?(view, "#qr")
      refute has_element?(view, "#inviteLink")

      assert response(get(conn, ~p"/merchant/card.pdf"), 403) =~ "unlocks once Jay approves"
      assert response(get(conn, ~p"/merchant/slips.pdf"), 403) =~ "unlocks once Jay approves"
    end

    test "the menu link is saved on the claim for Jay", %{conn: conn} do
      {conn, _user, lead, _brand} = owner!(conn)
      {:ok, view, _html} = live(conn, ~p"/merchant")

      view |> form("#menuLinkForm", %{menu_link: "https://www.doordash.com/store/lu"}) |> render_submit()
      assert has_element?(view, "#menuDone", "Menu received")
      assert Udo.Repo.reload!(lead).data["menu_url"] == "https://www.doordash.com/store/lu"
    end

    test "approved: their name, address and code; the card is theirs", %{conn: conn} do
      {conn, user, _lead, _brand} = owner!(conn, true)
      code = Udo.Repo.reload!(user).referral_code

      {:ok, view, html} = live(conn, ~p"/merchant")
      assert has_element?(view, ~s|#ownerState[data-state="approved"]|, "We'll turn you on")
      assert html =~ "Mama Lu&#39;s Kitchen"
      assert html =~ "Washington, DC 20002"
      assert html =~ "/d/" <> code
      assert has_element?(view, "#cardPdf")

      conn = get(conn, ~p"/merchant/card.pdf")
      pdf = response(conn, 200)
      assert get_resp_header(conn, "content-disposition") |> hd() =~ "driver-card-#{code}.pdf"
      assert pdf =~ "Mama Lu's Kitchen"
    end

    test "edit store details: street and suite save; name and code read-only once approved", %{conn: conn} do
      {conn, user, lead, _brand} = owner!(conn, true)
      {:ok, view, _html} = live(conn, ~p"/merchant")

      view |> element("#editStore") |> render_click()
      assert has_element?(view, "#storeForm")
      refute has_element?(view, "input#storeName")
      assert has_element?(view, "#storeCode", Udo.Repo.reload!(user).referral_code)

      view |> form("#storeForm", %{street: "412 H St NE, DC 20009"}) |> render_submit()
      assert has_element?(view, "#storeError", "Leave out the city, state and zip")

      render_submit(view, "save_store", %{"street" => "412 H St NE", "suite" => "Unit 2", "name" => "Other Place"})
      refute has_element?(view, "#storeForm")
      assert render(view) =~ "412 H St NE, Unit 2 · Washington, DC 20002"
      assert Udo.Brands.owned_brand(user).name == "Mama Lu's Kitchen"
      assert Udo.Repo.reload!(lead).data["suite"] == "Unit 2"
    end

    test "someone without a restaurant can't save one", %{conn: conn} do
      {conn, _user} = login(conn, digits())
      {:ok, view, _html} = live(conn, ~p"/merchant")

      render_click(view, "edit_store", %{})
      refute has_element?(view, "#storeForm")
      render_submit(view, "save_store", %{"street" => "1 Main St"})
      refute has_element?(view, "#storeForm")
    end
  end
end
