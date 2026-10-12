defmodule UdoWeb.Api.TalkToJayControllerTest do
  # Not async: the limits table and the site-variables copy are shared.
  use UdoWeb.ConnCase, async: false

  alias Udo.{Lead, Leads, Repo, SiteVariables}

  setup do
    SiteVariables.clear_cache()
    Leads.reset_limits()

    on_exit(fn ->
      SiteVariables.clear_cache()
      Leads.reset_limits()
    end)

    {:ok, _} = SiteVariables.update(%{"admin_phone" => "(555) 000-1111"})

    test = self()

    Req.Test.stub(Udo.Auth.SnsClient, fn conn ->
      send(test, :sns)
      Req.Test.text(conn, "<PublishResponse/>")
    end)

    :ok
  end

  defp call(conn, body, ip \\ "1.2.3.4") do
    conn
    |> put_req_header("x-forwarded-for", "10.0.0.1, #{ip}")
    |> post(~p"/api/v1/talk-to-jay", body)
  end

  # The text goes in the background: wait until no lead is "pending" before the test ends.
  defp await_texts(tries \\ 50) do
    pending = Enum.count(Repo.all(Lead), &(&1.data["text"] == "pending"))

    if pending > 0 and tries > 0 do
      Process.sleep(20)
      await_texts(tries - 1)
    end
  end

  @good %{
    "name" => "Sam Lee",
    "phone" => "(202) 555-0147",
    "page" => "/contact",
    "kind" => "other"
  }

  test "200 and a saved lead; a repeat is also 200", %{conn: conn} do
    assert json_response(call(conn, @good), 200) == %{"ok" => true}
    assert_receive :sns
    assert json_response(call(build_conn(), @good, "9.9.9.9"), 200) == %{"ok" => true}
    assert Repo.aggregate(Lead, :count) == 1
    await_texts()
  end

  test "422 with the message for bad input", %{conn: conn} do
    assert %{"error" => "Please add your name."} =
             json_response(call(conn, %{@good | "name" => ""}), 422)
  end

  test "429 when one IP asks too often", %{conn: conn} do
    for n <- 1..3, do: call(conn, %{@good | "phone" => "202555010#{n}"})

    assert %{"error" => "Too many requests." <> _} =
             json_response(call(build_conn(), %{@good | "phone" => "2025550109"}), 429)

    for _ <- 1..3, do: assert_receive(:sns)
    await_texts()
  end

  test "503 when no admin phone is set", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"admin_phone" => ""})
    assert %{"error" => "Couldn't reach Jay." <> _} = json_response(call(conn, @good), 503)
  end

  test "honeypot: looks sent, but no lead and no text", %{conn: conn} do
    assert json_response(call(conn, Map.put(@good, "website", "spam.com")), 200) == %{
             "ok" => true
           }

    assert Repo.aggregate(Lead, :count) == 0
    refute_receive :sns, 100
  end
end
