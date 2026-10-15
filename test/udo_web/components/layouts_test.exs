defmodule UdoWeb.LayoutsTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest

  defp flash_group(show) do
    render_component(&UdoWeb.Layouts.flash_group/1,
      flash: %{"error" => "This item is no longer available."},
      show_connection_flash: show
    )
  end

  test "connection pop-ups hidden: normal error flash still shows" do
    html = flash_group(false)

    refute html =~ ~s(id="client-error")
    refute html =~ ~s(id="server-error")
    assert html =~ "This item is no longer available."
  end

  test "connection pop-ups shown: both are on the page" do
    html = flash_group(true)

    assert html =~ ~s(id="client-error")
    assert html =~ ~s(id="server-error")
    assert html =~ "This item is no longer available."
  end
end
