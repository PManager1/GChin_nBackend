defmodule UdoWeb.JourneyLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "shows the design and skips the layout padding", %{conn: conn} do
    html = conn |> get(~p"/journey") |> html_response(200)
    assert html =~ "From the driver"

    {:ok, view, html} = live(conn, ~p"/journey")
    assert has_element?(view, "#journey-page")
    refute html =~ "sm:py-8 lg:px-8"
  end

  # Flicker on reload: the hook runs only after the socket connects, so the chapters must not
  # start hidden. Only sections the hook marks "pending" (well below the screen) are faded out.
  test "chapters are visible in the first HTML", %{conn: conn} do
    html = conn |> get(~p"/journey") |> html_response(200)

    assert html =~ ~r/class="reveal /
    refute html =~ ~r/class="[^"]*\breveal\b[^"]*\b(pending|in)\b/
    assert html =~ "#journey-page .reveal.pending:not(.in) { opacity: 0;"
    refute html =~ "#journey-page .reveal { opacity: 0"
  end

  test "shows all ten chapters, numbered", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/journey")

    assert html =~ "Driving Uber"
    assert html =~ "Founding seats are open"
    assert view |> element("#timeline li:nth-child(10)") |> render() =~ ">10</span>"
    refute has_element?(view, "#timeline li:nth-child(11)")
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, _view, html} = live(conn, ~p"/journey")

    assert html =~ "building Acme"
    assert html =~ "The first version of Acme"
    refute html =~ "%{company}"
  end

  test "chapter 14 shows the napkin photo, clickable to full screen", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/journey")

    assert has_element?(view, "button.zoom img[src='/images/Journey/NameNapkin.jpg']")
    assert has_element?(view, "#photoDlg")
    refute html =~ "Clip 14"
  end

  describe "chapter_media" do
    defp media_html(e) do
      e = Map.merge(%{title: "Chapter", media: []}, e)
      render_component(&UdoWeb.JourneyLive.chapter_media/1, e: e, i: 0)
    end

    test "no media shows the placeholder" do
      assert media_html(%{}) =~ "add video here"
    end

    test "one item has no dots or arrows" do
      html = media_html(%{media: [%{type: :photo, src: "/a.jpg", alt: "A"}]})

      assert html =~ ~s(src="/a.jpg")
      refute html =~ "dot "
      refute html =~ "next "
    end

    test "two items get two dots and arrows" do
      html =
        media_html(%{
          media: [
            %{type: :photo, src: "/a.jpg", alt: "A"},
            %{type: :video, src: "/b.mp4", poster: ""}
          ]
        })

      assert length(Regex.scan(~r/class="dot /, html)) == 2
      assert html =~ ~s(class="prev )
      assert html =~ ~s(class="next )
      assert html =~ ~s(data-src="/b.mp4")
    end
  end
end
