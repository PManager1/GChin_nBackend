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
    # Same savings math as /howitworks: 20 orders a day, $30, 30% → $4,763 a month.
    assert has_element?(view, "#savingsHas", "$4,763")
    assert has_element?(view, "#savingsHas", "$57,159")
    assert has_element?(view, "#savingsHas", "+$7.83")
    assert has_element?(view, "#stepsDone", "1")
    assert has_element?(view, ~s|#merchant-page[phx-hook]|)
  end

  test "savings math matches /howitworks" do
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

  describe "a real seat" do
    defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

    defp login(conn, phone) do
      user = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> phone})
      {init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)}), user}
    end

    defp seat!(phone) do
      Udo.Repo.insert!(%Udo.Lead{
        source: "seat_claim",
        kind: "restaurant",
        name: "Lu",
        phone: phone,
        data: %{"restaurant" => "Mama Lu's Kitchen", "zip" => "20002", "ref_code" => Udo.Referrals.generate_code()}
      })
    end

    defp confirm!(lead), do: {:ok, _} = Udo.Leads.confirm_seat(lead.id, nil, %{"city" => "Washington", "state" => "DC"})

    test "logged out: the sample store, no edit button", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/merchant")
      refute has_element?(view, "#editStore")
      assert has_element?(view, "#cardPdf")
    end

    test "not confirmed yet: shown, but no editing, no card and no invite link", %{conn: conn} do
      phone = digits()
      seat!(phone)
      {conn, _user} = login(conn, phone)

      {:ok, view, html} = live(conn, ~p"/merchant")
      assert html =~ "Mama Lu&#39;s Kitchen"
      refute has_element?(view, "#editStore")
      assert has_element?(view, "#seatPending")
      assert has_element?(view, "#cardLocked", "unlocks once Jay confirms")
      refute has_element?(view, "#cardPdf")
      refute has_element?(view, "#qr")
      refute has_element?(view, "#inviteLink")
      assert has_element?(view, "#inviteLocked")

      assert response(get(conn, ~p"/merchant/card.pdf"), 403) =~ "unlocks once Jay confirms"
    end

    test "confirmed: their name, address and seat code; the card is theirs", %{conn: conn} do
      phone = digits()
      lead = seat!(phone)
      confirm!(lead)
      code = lead.data["ref_code"]
      {conn, _user} = login(conn, phone)

      {:ok, view, html} = live(conn, ~p"/merchant")
      assert html =~ "Mama Lu&#39;s Kitchen"
      assert html =~ "Washington, DC 20002"
      assert html =~ "/d/" <> code
      assert has_element?(view, "#cardPdf")

      conn = get(conn, ~p"/merchant/card.pdf")
      pdf = response(conn, 200)
      assert get_resp_header(conn, "content-disposition") |> hd() =~ "driver-card-#{code}.pdf"
      assert pdf =~ "Mama Lu's Kitchen"
      assert pdf =~ code
    end

    test "edit store details: street and suite save; name and code are read-only", %{conn: conn} do
      phone = digits()
      lead = seat!(phone)
      confirm!(lead)
      {conn, _user} = login(conn, phone)
      {:ok, view, _html} = live(conn, ~p"/merchant")

      view |> element("#editStore") |> render_click()
      assert has_element?(view, "#storeForm")
      refute has_element?(view, "input#storeName")
      assert has_element?(view, "#storeCode", lead.data["ref_code"])

      # A street with a zip is rejected and the pop-up stays open.
      view |> form("#storeForm", %{street: "412 H St NE, DC 20009"}) |> render_submit()
      assert has_element?(view, "#storeError", "Leave out the city, state and zip")

      # A crafted name change is ignored once confirmed.
      render_submit(view, "save_store", %{"street" => "412 H St NE", "suite" => "Unit 2", "restaurant" => "Other Place"})
      refute has_element?(view, "#storeForm")
      assert render(view) =~ "412 H St NE, Unit 2 · Washington, DC 20002"

      data = Udo.Repo.reload!(lead).data
      assert {data["street"], data["suite"], data["restaurant"], data["zip"]} == {"412 H St NE", "Unit 2", "Mama Lu's Kitchen", "20002"}
    end

    test "someone else's seat can't be saved", %{conn: conn} do
      {conn, _user} = login(conn, digits())
      {:ok, view, _html} = live(conn, ~p"/merchant")

      render_click(view, "edit_store", %{})
      refute has_element?(view, "#storeForm")
      render_submit(view, "save_store", %{"street" => "1 Main St"})
      refute has_element?(view, "#storeForm")
    end
  end
end
