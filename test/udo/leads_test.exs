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
end
