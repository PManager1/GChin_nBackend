defmodule Udo.LeadsTest do
  # Not async: the limits table and the site-variables copy are shared by every test.
  use Udo.DataCase, async: false

  alias Udo.{Lead, Leads, Repo, SiteVariables}

  setup do
    SiteVariables.clear_cache()
    Leads.reset_limits()
    Application.put_env(:udo, :leads_retry_ms, 0)

    on_exit(fn ->
      SiteVariables.clear_cache()
      Leads.reset_limits()
      Application.delete_env(:udo, :leads_retry_ms)
    end)

    {:ok, _} = SiteVariables.update(%{"admin_phone" => "(555) 000-1111", "company_name" => "Acme"})
    :ok
  end

  # AWS stub: answers with the given statuses in order (last one repeats) and tells the test.
  defp stub_sns(statuses \\ [200]) do
    test = self()
    {:ok, agent} = Agent.start_link(fn -> statuses end)

    Req.Test.stub(Udo.Auth.SnsClient, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:sns, URI.decode_query(body)})

      status =
        Agent.get_and_update(agent, fn
          [s] -> {s, [s]}
          [s | rest] -> {s, rest}
        end)

      conn |> Plug.Conn.put_status(status) |> Req.Test.text("<PublishResponse/>")
    end)
  end

  defp request(overrides \\ %{}) do
    Map.merge(
      %{
        name: "Sam Lee",
        phone: "(202) 555-0147",
        page: "/contact",
        kind: "restaurant",
        ip: "1.2.3.4"
      },
      overrides
    )
    |> Leads.request_call()
  end

  # The text goes in the background: wait until the lead leaves "pending".
  defp await_text_status(id, tries \\ 50) do
    case Repo.get!(Lead, id).data["text"] do
      "pending" when tries > 0 ->
        Process.sleep(20)
        await_text_status(id, tries - 1)

      status ->
        status
    end
  end

  test "saves the lead, answers at once, then texts the admin" do
    stub_sns()

    assert {:ok, %Lead{} = lead} = request()
    assert lead.source == "talk_to_jay"
    assert lead.kind == "restaurant"
    assert lead.phone == "2025550147"
    assert lead.data == %{"page" => "/contact", "text" => "pending"}

    assert_receive {:sns, form}
    assert form["PhoneNumber"] == "+15550001111"
    assert form["Message"] =~ "Acme: Call lead NOW: Sam Lee, (202) 555-0147. From /contact."
    assert form["Message"] =~ "/a/leads"
    assert await_text_status(lead.id) == "sent"
  end

  test "the leads link in the text uses the Website Address from site settings" do
    stub_sns()
    {:ok, _} = SiteVariables.update(%{"site_domain" => "bigshiftco.com"})

    assert {:ok, lead} = request()
    assert_receive {:sns, form}
    assert form["Message"] =~ "Leads: https://bigshiftco.com/a/leads"
    assert await_text_status(lead.id) == "sent"
  end

  test "AWS fails twice: the lead stays, marked failed, after one retry" do
    stub_sns([500])

    assert {:ok, lead} = request()
    assert_receive {:sns, _}
    assert_receive {:sns, _}
    assert await_text_status(lead.id) == "failed"
    refute_receive {:sns, _}, 50
  end

  test "AWS fails once: the retry sends it" do
    stub_sns([500, 200])

    assert {:ok, lead} = request()
    assert await_text_status(lead.id) == "sent"
  end

  test "same phone again within 10 minutes is a repeat: nothing new saved" do
    stub_sns()

    assert {:ok, lead} = request()
    assert {:ok, :repeat} = request(%{phone: "1-202-555-0147", ip: "9.9.9.9"})
    assert Repo.aggregate(Lead, :count) == 1
    await_text_status(lead.id)
  end

  test "more than 3 requests from one IP are limited" do
    stub_sns()

    leads =
      for n <- 1..3 do
        assert {:ok, lead} = request(%{phone: "202555010#{n}"})
        lead
      end

    assert {:error, :limited} = request(%{phone: "2025550109"})
    assert Repo.aggregate(Lead, :count) == 3
    Enum.each(leads, &await_text_status(&1.id))
  end

  test "over 30 an hour: capped, nothing saved, one alert text" do
    stub_sns()
    hour = div(System.system_time(:millisecond), 60 * 60_000)
    :ets.insert(:talk_to_jay_limits, {{:hour, hour}, 30})

    assert Leads.texts_capped?()
    assert {:error, :capped} = request()
    assert {:error, :capped} = request(%{phone: "2025550100", ip: "5.5.5.5"})
    assert Repo.aggregate(Lead, :count) == 0

    assert_receive {:sns, form}
    assert form["Message"] =~ "Talk to Jay hit 30 requests this hour"
    refute_receive {:sns, _}, 100
  end

  test "bad input" do
    assert {:error, :invalid, "Please add your name."} = request(%{name: "  "})

    assert {:error, :invalid, "Please enter a 10-digit phone number."} =
             request(%{phone: "555-0147"})
  end

  test "no admin phone: unavailable, nothing saved" do
    {:ok, _} = SiteVariables.update(%{"admin_phone" => ""})

    assert {:error, :unavailable} = request()
    assert Repo.aggregate(Lead, :count) == 0
  end

  test "names lose line breaks and links; odd kind and page are cleaned" do
    assert Leads.clean_name("Sam\nLee http://spam.example/x  www.bad.com ok") == "Sam Lee ok"

    stub_sns()
    assert {:ok, lead} = request(%{kind: "hacker", page: "javascript:alert(1)"})
    assert lead.kind == "other"
    assert lead.data["page"] == "/"
    await_text_status(lead.id)
  end

  test "data over 4 KB is refused" do
    changeset =
      Lead.changeset(%Lead{}, %{
        source: "google",
        kind: "other",
        name: "X",
        data: %{"raw" => String.duplicate("a", 5_000)}
      })

    assert %{data: ["is too big (max 4 KB)"]} = errors_on(changeset)
  end

  test "check off, undo, delete, repeat counts" do
    a = Repo.insert!(%Lead{source: "talk_to_jay", kind: "other", name: "A", phone: "2025550147"})
    b = Repo.insert!(%Lead{source: "talk_to_jay", kind: "other", name: "B", phone: "2025550147"})
    admin = Udo.ChatFixtures.user!()

    assert {:ok, %{status: "done", checked_by: by}} = Leads.toggle_check(a.id, admin.id)
    assert by == admin.id
    assert Leads.count_open() == 1
    assert [%{id: first} | _] = Leads.list()
    assert first == b.id

    assert {:ok, %{status: "open", checked_at: nil}} = Leads.toggle_check(a.id, admin.id)
    assert Leads.repeat_counts([a, b]) == %{a.id => 1, b.id => 2}

    assert {:ok, _} = Leads.delete(b.id)
    assert Leads.count_open() == 1
  end

  describe "add_lead/2 and edit_lead/2 (/a/leads)" do
    test "adds a manual lead, then edits it; other data keys stay" do
      admin = Udo.ChatFixtures.user!()

      assert {:ok, lead} =
               Leads.add_lead(
                 %{"name" => " Pat ", "phone" => "+1 (202) 555-0199", "email" => "", "kind" => "driver", "note" => "Called in"},
                 admin.id
               )

      assert %{source: "manual", kind: "driver", name: "Pat", phone: "2025550199", email: nil, status: "open"} = lead
      assert lead.data == %{"note" => "Called in", "added_by" => admin.id, "page" => "/a/leads"}

      assert {:ok, lead} =
               Leads.edit_lead(lead.id, %{"name" => "Pat Lee", "phone" => "", "email" => "pat@x.com", "kind" => "customer", "note" => ""})

      assert %{name: "Pat Lee", phone: nil, email: "pat@x.com", kind: "customer"} = lead
      assert lead.data == %{"added_by" => admin.id, "page" => "/a/leads"}
    end

    test "city on a manual lead; a seat claim's details edit, codes and links stay" do
      assert {:ok, lead} =
               Leads.add_lead(%{"name" => "Pat", "kind" => "other", "city" => " Arlington "}, nil)

      assert lead.data["city"] == "Arlington"

      seat =
        Repo.insert!(%Lead{
          source: "seat_claim",
          kind: "restaurant",
          name: "Maria",
          phone: "2025550147",
          data: %{"restaurant" => "Tacos", "zip" => "20001", "ref_code" => "ABC", "user_id" => "u1", "suite" => "2"}
        })

      ok = %{"name" => "Maria", "kind" => "restaurant", "restaurant" => "Maria's Tacos", "zip" => "20002",
             "state" => "dc", "city" => "Washington", "suite" => "", "street" => "1 Main St", "ref_code" => "HACK"}

      assert {:error, :invalid, "State is two letters, like DC."} = Leads.edit_lead(seat.id, %{ok | "state" => "DCX"})
      assert {:error, :invalid, "Add the restaurant's name."} = Leads.edit_lead(seat.id, %{ok | "restaurant" => " "})

      assert {:ok, %{data: data}} = Leads.edit_lead(seat.id, ok)

      assert data == %{"restaurant" => "Maria's Tacos", "zip" => "20002", "state" => "DC", "city" => "Washington",
                       "street" => "1 Main St", "ref_code" => "ABC", "user_id" => "u1"}
    end

    test "a restaurant request's match key follows its new name" do
      {:ok, lead} = Leads.request_restaurant(%{restaurant: "Pho One", zip: "20001", contact: ""})

      assert {:ok, %{data: data}} =
               Leads.edit_lead(lead.id, %{"name" => "The Pho Two!", "kind" => "customer", "zip" => "20003"})

      assert %{"restaurant_key" => "pho two", "zip" => "20003"} = data
    end

    test "checks name, phone, email and kind" do
      ok = %{"name" => "Pat", "phone" => "", "email" => "", "kind" => "other", "note" => ""}

      assert {:error, :invalid, "Add a name."} = Leads.add_lead(%{ok | "name" => " "}, nil)
      assert {:error, :invalid, "Phone must be 10 digits."} = Leads.add_lead(%{ok | "phone" => "555"}, nil)
      assert {:error, :invalid, "Enter a valid email."} = Leads.add_lead(%{ok | "email" => "nope"}, nil)
      assert {:error, :invalid, "Pick a kind."} = Leads.add_lead(%{ok | "kind" => "boss"}, nil)
      assert {:error, :not_found} = Leads.edit_lead(Ecto.UUID.generate(), ok)
      assert {:error, :not_found} = Leads.edit_lead("junk", ok)
    end
  end

  describe "request_restaurant/1" do
    defp ask(overrides \\ %{}) do
      Map.merge(%{restaurant: "Ben's Pho House", zip: "20003", contact: "", ip: "5.6.7.8"}, overrides)
      |> Leads.request_restaurant()
    end

    test "saves a customer lead with the zip and a match key, sends no text" do
      assert {:ok, lead} = ask(%{contact: "(202) 555-0147"})

      assert %{source: "restaurant_request", kind: "customer", name: "Ben's Pho House", phone: "2025550147"} = lead
      assert lead.data == %{"zip" => "20003", "restaurant_key" => "bens pho house", "page" => "/"}

      assert {:ok, %{email: "sam@example.com", phone: nil}} = ask(%{contact: "sam@example.com", ip: "9.9.9.9"})
      assert {:ok, %{email: nil, phone: nil}} = ask(%{ip: "8.8.8.8"})
    end

    test "bad input" do
      assert {:error, :invalid, "Add the restaurant's name."} = ask(%{restaurant: "  "})
      assert {:error, :invalid, "Enter a 5-digit zip code."} = ask(%{zip: "2000"})
      assert {:error, :invalid, "Enter a 10-digit phone number or an email."} = ask(%{contact: "call me"})
      assert Repo.aggregate(Lead, :count) == 0
    end

    test "more than 3 from one IP are limited, counted apart from Talk to Jay" do
      for _ <- 1..3, do: assert({:ok, _} = ask())
      assert {:error, :limited} = ask()
      assert Repo.aggregate(Lead, :count) == 3

      assert Leads.hit_ip("5.6.7.8") == :ok
    end

    test "match key ignores case, punctuation and a leading \"the\"" do
      assert Leads.restaurant_key("The Ben's  Pho!") == "bens pho"
      assert Leads.restaurant_key("bens pho") == "bens pho"
    end

    test "top_restaurant_requests counts by name key and zip, most asked first" do
      {:ok, _} = ask(%{restaurant: "bens pho", ip: "1.1.1.1"})
      {:ok, _} = ask(%{restaurant: "Ben's Pho", ip: "1.1.1.2"})
      {:ok, _} = ask(%{restaurant: "Ben's Pho", zip: "60614", ip: "1.1.1.3"})
      {:ok, _} = ask(%{restaurant: "Taco Spot", ip: "1.1.1.4"})

      assert [%{name: "Ben's Pho", zip: "20003", count: 2} | rest] = Leads.top_restaurant_requests()
      assert length(rest) == 2
    end
  end

  describe "claim_restaurant/1 (/owner and /claimstore)" do
    defp claim(overrides \\ %{}) do
      Map.merge(
        %{
          name: "Ana Diaz",
          phone: "(202) 555-0123",
          restaurant: "Pho House",
          address: "412 H St NE",
          zip: "20003",
          page: "/owner",
          ip: "9.9.9.9"
        },
        overrides
      )
      |> Leads.claim_restaurant()
    end

    test "/owner: saves a seat_claim with no code and texts the admin" do
      stub_sns()

      assert {:ok, lead} = claim(%{ref: " jay-1 "})
      assert %{source: "seat_claim", kind: "restaurant", name: "Ana Diaz", phone: "2025550123"} = lead
      assert %{"restaurant" => "Pho House", "address" => "412 H St NE", "zip" => "20003", "page" => "/owner", "role" => "Owner", "ref" => "JAY-1"} = lead.data
      refute Map.has_key?(lead.data, "ref_code")

      assert_receive {:sns, form}
      assert form["Message"] =~ "Call lead NOW: Ana Diaz (Pho House), (202) 555-0123. From /owner."
      assert await_text_status(lead.id) == "sent"
    end

    test "/claimstore: the same lead type, with email, role, address and the picked map point" do
      stub_sns()
      place = %{lat: 38.9, lng: -77.0, city: "Washington", zip: "20001", formatted: "x", place_id: "abc"}

      assert {:ok, lead} =
               claim(%{
                 zip: nil,
                 email: "maria@tacos.com",
                 role: "Manager",
                 address: "1 Main St, Washington, DC 20001, USA",
                 place: place,
                 page: "/claimstore"
               })

      assert lead.source == "seat_claim"
      assert lead.email == "maria@tacos.com"

      assert %{"zip" => "20001", "role" => "Manager", "page" => "/claimstore", "address" => "1 Main St, Washington, DC 20001, USA",
               "lat" => 38.9, "lng" => -77.0, "city" => "Washington", "place_id" => "abc"} = lead.data
    end

    test "any US zip is fine; the zip can come from the end of a typed address" do
      stub_sns()
      assert {:ok, %{data: %{"zip" => "23423"}}} = claim(%{zip: "23423"})
      assert {:ok, %{data: %{"zip" => "60614"}}} = claim(%{zip: nil, address: "2 Clark St, Chicago, IL 60614", ip: "9.9.9.8"})
    end

    test "bad input is refused, nothing saved" do
      assert {:error, :invalid, "Please enter a 10-digit phone number."} = claim(%{phone: "123"})
      assert {:error, :invalid, "Add your restaurant's street address."} = claim(%{address: " "})
      assert {:error, :invalid, "Enter a 5-digit zip code."} = claim(%{zip: "2000"})
      assert {:error, :invalid, "Enter a 5-digit zip code."} = claim(%{zip: nil, address: "1 Main St"})
      assert {:error, :invalid, "Add your restaurant's name."} = claim(%{restaurant: " "})
      assert {:error, :invalid, "Please add your name."} = claim(%{name: ""})
      assert {:error, :invalid, "Enter a valid email."} = claim(%{email: "nope"})
      assert Repo.aggregate(Lead, :count) == 0
    end

    test "an unknown role is saved as Owner" do
      stub_sns()
      assert {:ok, %{data: %{"role" => "Owner"}}} = claim(%{role: "Boss"})
    end

    test "more than 3 from one IP are limited, from either page" do
      stub_sns()
      for page <- ["/owner", "/claimstore", "/owner"], do: assert({:ok, _} = claim(%{page: page}))
      assert {:error, :limited} = claim(%{page: "/claimstore"})
      assert Repo.aggregate(Lead, :count) == 3
      assert Leads.hit_ip("9.9.9.9") == :ok
    end

    test "the ?claim= token finds the claim; a forged one doesn't" do
      stub_sns()
      {:ok, lead} = claim()
      token = Leads.claim_token(lead)

      assert Leads.claim_from_token(token).id == lead.id
      assert Leads.claim_from_token(token <> "x") == nil
      assert Leads.claim_from_token(nil) == nil
    end
  end

  describe "join_waitlist/1" do
    defp wait(overrides \\ %{}) do
      Map.merge(%{email: "chef@bistro.ca", city: "Toronto", zip: "M5V 2T6", ip: "8.8.8.8"}, overrides)
      |> Leads.join_waitlist()
    end

    test "works for any country, sends no text" do
      assert {:ok, lead} = wait()
      assert %{source: "owner_waitlist", kind: "restaurant", name: "Toronto", email: "chef@bistro.ca"} = lead
      assert lead.data == %{"city" => "Toronto", "zip" => "M5V 2T6", "page" => "/owner"}
      assert {:ok, _} = wait(%{city: "London, UK", zip: ""})
      refute_receive {:sns, _}, 50
    end

    test "bad email or no city is refused" do
      assert {:error, :invalid, "Enter a valid email."} = wait(%{email: "nope"})
      assert {:error, :invalid, "Add your city."} = wait(%{city: ""})
    end

    test "more than 3 from one IP are limited" do
      for _ <- 1..3, do: assert({:ok, _} = wait())
      assert {:error, :limited} = wait()
    end
  end

  describe "driver_ref/1 (/drive)" do
    test "saves the driver with the code, the restaurant and the texts consent" do
      code = owner_with_brand!("Ben's Pho House", approved: true).referral_code

      assert {:ok, lead} = Leads.driver_ref(%{name: " Sam ", phone: "(202) 555-0199", code: String.downcase(code), ip: "1.2.3.4"})
      assert {lead.source, lead.kind, lead.name, lead.phone} == {"driver_ref", "driver", "Sam", "2025550199"}
      assert %{"ref_code" => ^code, "restaurant" => "Ben's Pho House", "page" => "/drive", "consent" => true} = lead.data
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["consent_at"])
    end

    test "a restaurant Jay hasn't approved: its name isn't saved (Jay hasn't checked it)" do
      code = owner_with_brand!("Fake Name", approved: false).referral_code

      assert {:ok, lead} = Leads.driver_ref(%{name: "Sam", phone: "2025550196", code: code})
      assert lead.data["ref_code"] == code
      refute Map.has_key?(lead.data, "restaurant")
    end

    test "an unknown code still saves, without a restaurant" do
      assert {:ok, lead} = Leads.driver_ref(%{name: "Sam", phone: "2025550198", code: "NOPE-NOT-A-CODE"})
      refute Map.has_key?(lead.data, "restaurant")
    end

    test "name and a 10-digit phone are required" do
      assert {:error, :invalid, "Please add your first name."} = Leads.driver_ref(%{name: " ", phone: "2025550197"})
      assert {:error, :invalid, "Please enter a 10-digit mobile number."} = Leads.driver_ref(%{name: "Sam", phone: "555"})
    end

    test "3 per IP per 10 minutes" do
      for i <- 1..3, do: assert({:ok, _} = Leads.driver_ref(%{name: "Sam", phone: "202555010#{i}", ip: "9.9.9.9"}))
      assert {:error, :limited} = Leads.driver_ref(%{name: "Sam", phone: "2025550109", ip: "9.9.9.9"})
    end
  end

  describe "creator_apply/1 (/influencer)" do
    import Swoosh.TestAssertions

    setup do
      Udo.Mailer.reset_limits()
      on_exit(&Udo.Mailer.reset_limits/0)
      {:ok, _} = SiteVariables.update(%{"notify_email" => "jay@acme.com"})
      :ok
    end

    defp apply_creator(overrides \\ %{}) do
      Map.merge(
        %{name: " Ana Ruiz ", email: "ana@eats.com", handles: "@anaeats, @ana.tok", city: "Washington", knows_owners: "Two taco shops", ip: "7.7.7.7"},
        overrides
      )
      |> Leads.creator_apply()
    end

    test "saves the creator (kind other: the database allows no new kinds) and emails Jay" do
      assert {:ok, lead} = apply_creator()
      assert %{source: "creator_apply", kind: "other", name: "Ana Ruiz", email: "ana@eats.com"} = lead

      assert lead.data == %{
               "handles" => "@anaeats, @ana.tok",
               "city" => "Washington",
               "knows_owners" => "Two taco shops",
               "page" => "/influencer"
             }

      assert_email_sent(fn email ->
        assert email.subject == "Creator application: Ana Ruiz"
        assert email.reply_to == {"", "ana@eats.com"}
        assert email.text_body =~ "@anaeats, @ana.tok"
      end)

      refute_receive {:sns, _}, 50
    end

    test "knows_owners is optional" do
      assert {:ok, lead} = apply_creator(%{knows_owners: ""})
      refute Map.has_key?(lead.data, "knows_owners")
    end

    test "a filled honeypot is a bot: answered OK, nothing saved or sent" do
      assert {:ok, :ignored} = apply_creator(%{website: "http://spam.example"})
      assert Repo.aggregate(from(l in Lead, where: l.source == "creator_apply"), :count) == 0
      assert_no_email_sent()
    end

    test "name, a valid email, a handle and a city are required" do
      assert {:error, :invalid, "Please add your name."} = apply_creator(%{name: " "})
      assert {:error, :invalid, "Enter a valid email."} = apply_creator(%{email: "nope"})
      assert {:error, :invalid, "Add your Instagram or TikTok handle."} = apply_creator(%{handles: ""})
      assert {:error, :invalid, "Add your city."} = apply_creator(%{city: ""})
    end

    test "3 per IP per 10 minutes" do
      for _ <- 1..3, do: assert({:ok, _} = apply_creator())
      assert {:error, :limited} = apply_creator()
    end
  end

  # ── The claim after /owner or /claimstore ──

  defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

  defp account!(digits), do: Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> digits})

  # A user who owns a brand (approved or not), for the restaurant name on driver cards.
  defp owner_with_brand!(name, approved: approved?) do
    owner = account!(digits())

    Repo.insert!(%Udo.Brands.Brand{
      id: Udo.Brands.Brand.new_id(),
      name: name,
      brand_type: "restaurant",
      is_active: false,
      owner_user_id: owner.id,
      owner_approved_at: if(approved?, do: DateTime.utc_now() |> DateTime.truncate(:second))
    })

    owner
  end

  defp claim!(phone, data \\ %{}) do
    Repo.insert!(%Lead{
      source: "seat_claim",
      kind: "restaurant",
      name: "Ben",
      phone: phone,
      data: Map.merge(%{"restaurant" => "Ben's Pho House", "zip" => "20002"}, data)
    })
  end

  describe "state_for_zip/1 and city_for_zip/1" do
    test "DC area" do
      assert {Leads.state_for_zip("20002"), Leads.city_for_zip("20002")} == {"DC", "Washington"}
      assert {Leads.state_for_zip("20740"), Leads.city_for_zip("20740")} == {"MD", ""}
      assert {Leads.state_for_zip("22201"), Leads.city_for_zip("22201")} == {"VA", ""}
      assert Leads.state_for_zip("10001") == nil
    end
  end

  describe "change_claim_phone/2" do
    test "fixes a mistyped number before the first text" do
      lead = claim!(digits())
      assert {:ok, lead} = Leads.change_claim_phone(lead, "(202) 555-0177")
      assert lead.phone == "2025550177"
      assert {:error, :invalid, "Please enter a 10-digit phone number."} = Leads.change_claim_phone(lead, "55")
    end

    test "not after the first text was sent (a shared link can't take the claim over)" do
      lead = claim!(digits(), %{"code_sent_at" => "2026-10-15T12:00:00Z"})
      assert {:error, :invalid, _} = Leads.change_claim_phone(lead, "2025550177")
      assert Repo.reload!(lead).phone == lead.phone
    end
  end

  describe "unfinished_claim_for/1" do
    test "the newest claim with the user's phone whose setup isn't done" do
      phone = digits()
      user = account!(phone)
      _done = claim!(phone, %{"setup_done_at" => "2026-10-15T12:00:00Z"})
      open = claim!(phone)

      assert Leads.unfinished_claim_for(user).id == open.id
      assert Leads.unfinished_claim_for(account!(digits())) == nil
      assert Leads.unfinished_claim_for(nil) == nil
    end
  end

  describe "update_claim/2" do
    test "merges keys, stamps :now, drops blanks" do
      lead = claim!(digits(), %{"suite" => "2"})
      assert {:ok, lead} = Leads.update_claim(lead, %{"menu_url" => "https://m.example", "setup_done_at" => :now, "suite" => ""})
      assert lead.data["menu_url"] == "https://m.example"
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["setup_done_at"])
      refute Map.has_key?(lead.data, "suite")
      assert lead.data["restaurant"] == "Ben's Pho House"
    end
  end
end
