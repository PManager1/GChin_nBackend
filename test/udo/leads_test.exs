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

  describe "claim_store/1" do
    defp claim(overrides \\ %{}) do
      Map.merge(
        %{
          name: "Maria Lopez",
          phone: "202-555-0100",
          email: "maria@tacos.com",
          business: "Maria's Tacos",
          address: "1 Main St, Washington, DC 20001",
          role: "Owner",
          ref: "",
          place: nil,
          ip: "5.6.7.8"
        },
        overrides
      )
      |> Leads.claim_store()
    end

    test "saves a restaurant lead tagged store_claim, with the business details" do
      assert {:ok, lead} = claim()

      assert %{source: "store_claim", kind: "restaurant", name: "Maria Lopez", phone: "2025550100"} = lead
      assert lead.email == "maria@tacos.com"

      assert lead.data == %{
               "business" => "Maria's Tacos",
               "address" => "1 Main St, Washington, DC 20001",
               "role" => "Owner",
               "page" => "/claimstore"
             }
    end

    test "a picked Google suggestion adds its map point" do
      place = %{lat: 38.9, lng: -77.0, city: "Washington", zip: "20001", formatted: "x", place_id: "abc"}
      assert {:ok, lead} = claim(%{place: place, ref: "jay1"})

      assert %{"lat" => 38.9, "lng" => -77.0, "city" => "Washington", "zip" => "20001", "place_id" => "abc", "ref" => "jay1"} =
               lead.data
    end

    test "more than 3 from one IP are limited, counted apart from the other forms" do
      for _ <- 1..3, do: assert({:ok, _} = claim())
      assert {:error, :limited} = claim()
      assert Repo.aggregate(Lead, :count) == 3

      assert Leads.hit_ip("5.6.7.8") == :ok
      assert Leads.hit_ip("5.6.7.8", :restaurant_request) == :ok
    end
  end

  describe "claim_seat/1" do
    defp seat(overrides \\ %{}) do
      Map.merge(
        %{
          name: "Ana Diaz",
          phone: "(202) 555-0123",
          restaurant: "Pho House",
          zip: "20003",
          menu_url: "",
          ip: "9.9.9.9"
        },
        overrides
      )
      |> Leads.claim_seat()
    end

    test "saves a seat_claim with a new invite code and texts the admin" do
      stub_sns()

      assert {:ok, %{lead: lead, ref_code: code}} = seat(%{menu_url: "https://menu.example/pho"})
      assert %{source: "seat_claim", kind: "restaurant", name: "Ana Diaz", phone: "2025550123"} = lead
      assert code =~ ~r/^[A-Z2-9]{7}$/

      assert %{
               "restaurant" => "Pho House",
               "zip" => "20003",
               "menu_url" => "https://menu.example/pho",
               "ref_code" => ^code,
               "page" => "/owner"
             } = lead.data

      assert_receive {:sns, form}
      assert form["Message"] =~ "Call lead NOW: Ana Diaz (Pho House), (202) 555-0123. From /owner."
      assert await_text_status(lead.id) == "sent"
    end

    test "two restaurants with the same name get different codes" do
      stub_sns()
      assert {:ok, %{ref_code: a}} = seat()
      assert {:ok, %{ref_code: b}} = seat(%{phone: "202-555-0199"})
      assert a != b
      assert Udo.Referrals.taken?(a)
    end

    test "bad input and areas that aren't open are refused" do
      assert {:error, :invalid, "Please enter a 10-digit phone number."} = seat(%{phone: "123"})
      assert {:error, :invalid, "Enter a 5-digit zip code."} = seat(%{zip: "2000"})
      assert {:error, :invalid, "Enter a 5-digit zip code."} = seat(%{zip: "abcde"})
      assert {:error, :invalid, "Founding seats aren't open in 60614 yet."} = seat(%{zip: "60614"})
      assert {:error, :invalid, _} = seat(%{menu_url: "javascript:alert(1)"})
      assert {:error, :invalid, "Add your restaurant's name."} = seat(%{restaurant: " "})
      assert Repo.aggregate(Lead, :count) == 0
    end

    test "open areas: DC, nearby Maryland (incl. 206) and Virginia" do
      for zip <- ~w(20003 20601 20814 22201), do: assert(Leads.open_zip?(zip), zip)
      for zip <- ~w(60614 11211 2000 M5V2T6), do: refute(Leads.open_zip?(zip), zip)
    end

    test "more than 3 from one IP are limited" do
      stub_sns()
      for _ <- 1..3, do: assert({:ok, _} = seat())
      assert {:error, :limited} = seat()
      assert Repo.aggregate(Lead, :count) == 3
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
      code = Udo.Referrals.generate_code()

      Repo.insert!(%Lead{
        source: "seat_claim",
        kind: "restaurant",
        name: "Ben",
        phone: "2025550100",
        data: %{"restaurant" => "Ben's Pho House", "ref_code" => code, "confirmed_at" => "2026-10-14T12:00:00Z"}
      })

      assert {:ok, lead} = Leads.driver_ref(%{name: " Sam ", phone: "(202) 555-0199", code: String.downcase(code), ip: "1.2.3.4"})
      assert {lead.source, lead.kind, lead.name, lead.phone} == {"driver_ref", "driver", "Sam", "2025550199"}
      assert %{"ref_code" => ^code, "restaurant" => "Ben's Pho House", "page" => "/drive", "consent" => true} = lead.data
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["consent_at"])
    end

    test "an unconfirmed seat's name isn't saved (Jay hasn't checked it)" do
      code = Udo.Referrals.generate_code()
      Repo.insert!(%Lead{source: "seat_claim", kind: "restaurant", name: "Ben", phone: "2025550100", data: %{"restaurant" => "Fake Name", "ref_code" => code}})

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

  # ── Seat confirmation and the owner's account ──

  defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

  defp account!(digits), do: Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> digits})

  defp seat!(phone, data \\ %{}) do
    Repo.insert!(%Lead{
      source: "seat_claim",
      kind: "restaurant",
      name: "Ben",
      phone: phone,
      data: Map.merge(%{"restaurant" => "Ben's Pho House", "zip" => "20002", "ref_code" => Udo.Referrals.generate_code()}, data)
    })
  end

  defp confirmed!(phone, data \\ %{}),
    do: seat!(phone, Map.merge(%{"confirmed_at" => "2026-10-14T12:00:00Z", "city" => "Washington", "state" => "DC"}, data))

  @place %{"city" => "Washington", "state" => "dc"}

  describe "state_for_zip/1 and city_for_zip/1" do
    test "open areas" do
      assert {Leads.state_for_zip("20002"), Leads.city_for_zip("20002")} == {"DC", "Washington"}
      assert {Leads.state_for_zip("20740"), Leads.city_for_zip("20740")} == {"MD", ""}
      assert {Leads.state_for_zip("22201"), Leads.city_for_zip("22201")} == {"VA", ""}
      assert Leads.state_for_zip("10001") == nil
    end
  end

  describe "confirm_seat/3" do
    test "no account yet: confirmed, city and state saved, not linked" do
      lead = seat!(digits())
      admin_id = Ecto.UUID.generate()

      assert {:ok, lead} = Leads.confirm_seat(lead.id, admin_id, @place)
      assert %{"city" => "Washington", "state" => "DC", "confirmed_by" => ^admin_id} = lead.data
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["confirmed_at"])
      refute Map.has_key?(lead.data, "user_id")
    end

    test "an account with that phone: linked now, and it takes the seat's code" do
      phone = digits()
      owner = account!(phone)
      lead = seat!(phone)

      assert {:ok, lead} = Leads.confirm_seat(lead.id, Ecto.UUID.generate(), @place)
      assert lead.data["user_id"] == owner.id
      assert Repo.reload!(owner).referral_code == lead.data["ref_code"]
    end

    test "drivers who scanned the card before are credited" do
      phone = digits()
      lead = seat!(phone)
      driver_phone = digits()
      driver = account!(driver_phone)
      Repo.insert!(%Lead{source: "driver_ref", kind: "driver", name: "Sam", phone: driver_phone, data: %{"ref_code" => lead.data["ref_code"]}})
      assert Udo.Referrals.attach_driver_ref(driver.id) == {:ok, "pending_owner"}

      owner = account!(phone)
      assert {:ok, _} = Leads.confirm_seat(lead.id, Ecto.UUID.generate(), @place)
      assert Repo.get_by!(Udo.Referrals.Referral, referred_id: driver.id).referrer_id == owner.id
    end

    test "city and a 2-letter state are required; only once; only seat claims" do
      lead = seat!(digits())
      assert {:error, :invalid, "Add the city."} = Leads.confirm_seat(lead.id, nil, %{"city" => " ", "state" => "DC"})
      assert {:error, :invalid, "State is two letters, like DC."} = Leads.confirm_seat(lead.id, nil, %{"city" => "Washington", "state" => "D"})

      assert {:ok, _} = Leads.confirm_seat(lead.id, nil, @place)
      assert {:error, :invalid, "This seat is already confirmed."} = Leads.confirm_seat(lead.id, nil, @place)

      other = Repo.insert!(%Lead{source: "talk_to_jay", kind: "other", name: "Sam", data: %{}})
      assert Leads.confirm_seat(other.id, nil, @place) == {:error, :not_found}
      assert Leads.confirm_seat("nope", nil, @place) == {:error, :not_found}
    end
  end

  describe "seat_for_user/1" do
    test "one confirmed claim with their phone: linked at login" do
      phone = digits()
      lead = confirmed!(phone)
      owner = account!(phone)

      assert {:owner, linked} = Leads.seat_for_user(owner)
      assert linked.id == lead.id and linked.data["user_id"] == owner.id
      # Next time it's found by the link.
      assert {:owner, %Lead{id: id}} = Leads.seat_for_user(owner)
      assert id == lead.id
    end

    test "two confirmed claims with one phone: nothing is picked" do
      phone = digits()
      confirmed!(phone)
      confirmed!(phone)
      assert Leads.seat_for_user(account!(phone)) == nil
    end

    test "one unconfirmed claim: view only, not linked" do
      phone = digits()
      lead = seat!(phone)
      assert {:view, %Lead{id: id}} = Leads.seat_for_user(account!(phone))
      assert id == lead.id
      refute Map.has_key?(Repo.reload!(lead).data, "user_id")
    end

    test "no claim, or nobody logged in" do
      assert Leads.seat_for_user(account!(digits())) == nil
      assert Leads.seat_for_user(nil) == nil
    end
  end

  describe "update_seat/3" do
    setup do
      phone = digits()
      owner = account!(phone)
      {:ok, lead} = Leads.confirm_seat(seat!(phone).id, nil, @place)
      %{owner: owner, lead: lead}
    end

    test "street and suite saved; zip, city, state, code and name untouched", %{owner: owner, lead: lead} do
      attrs = %{"street" => " 412 H St NE ", "suite" => "Unit 2", "restaurant" => "Other Place", "zip" => "20009", "ref_code" => "X"}
      assert {:ok, saved} = Leads.update_seat(lead, owner, attrs)

      assert %{"street" => "412 H St NE", "suite" => "Unit 2", "restaurant" => "Ben's Pho House", "zip" => "20002"} = saved.data
      assert saved.data["ref_code"] == lead.data["ref_code"]
      assert Leads.seat_address(saved.data) == "412 H St NE, Unit 2 · Washington, DC 20002"

      # A blank suite is removed.
      assert {:ok, saved} = Leads.update_seat(saved, owner, %{"street" => "412 H St NE", "suite" => ""})
      refute Map.has_key?(saved.data, "suite")
    end

    test "a street that ends in a zip is rejected", %{owner: owner, lead: lead} do
      assert {:error, :invalid, "Leave out the city, state and zip. They come from your seat."} =
               Leads.update_seat(lead, owner, %{"street" => "412 H St NE, Washington DC 20009"})

      # A 5-digit house number is fine.
      assert {:ok, _} = Leads.update_seat(lead, owner, %{"street" => "12345 Georgia Ave NW"})
    end

    test "only the linked owner", %{lead: lead} do
      assert Leads.update_seat(lead, account!(digits()), %{"street" => "1 Main St"}) == {:error, :not_owner}
    end

    test "the name can change before confirmation" do
      phone = digits()
      owner = account!(phone)
      lead = seat!(phone, %{"user_id" => owner.id})

      assert {:ok, saved} = Leads.update_seat(lead, owner, %{"restaurant" => " Ben's Noodles ", "street" => ""})
      assert saved.data["restaurant"] == "Ben's Noodles"
      assert {:error, :invalid, "Add your restaurant's name."} = Leads.update_seat(saved, owner, %{"restaurant" => " "})
    end
  end

  describe "link_seat_by_phone/1 (/a/leads)" do
    test "links a confirmed seat to the account with its phone" do
      phone = digits()
      lead = confirmed!(phone)
      assert Leads.link_seat_by_phone(lead.id) == {:error, :no_account}

      owner = account!(phone)
      assert {:ok, linked} = Leads.link_seat_by_phone(lead.id)
      assert linked.data["user_id"] == owner.id
    end

    test "never an unconfirmed seat, or one linked to someone else" do
      phone = digits()
      account!(phone)
      assert Leads.link_seat_by_phone(seat!(phone).id) == {:error, :not_confirmed}

      other = account!(digits())
      assert Leads.link_seat_by_phone(confirmed!(phone, %{"user_id" => other.id}).id) == {:error, :linked_to_other}
    end
  end
end
