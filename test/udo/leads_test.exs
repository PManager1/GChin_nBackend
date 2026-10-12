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

    {:ok, _} = SiteVariables.update(%{"admin_phone" => "(555) 000-1111"})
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
    assert form["Message"] =~ "BigShift: Call lead NOW: Sam Lee, (202) 555-0147. From /contact."
    assert form["Message"] =~ "/admin/leads"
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
end
