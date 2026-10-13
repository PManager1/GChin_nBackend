defmodule UdoWeb.HeaderComponentTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use Udo.DataCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  defp logo, do: render_component(&UdoWeb.HeaderComponent.logo/1, %{})

  test "the logo shows the company name from site settings, colored like the footer" do
    {:ok, _} = SiteVariables.update(%{"company_name" => "BigShift"})

    assert logo() =~ ~r/class="text-\[#F47A2A\]">Big<\/span>/
    assert logo() =~ ~r/class="text-gray-800">Shift<\/span>/
  end

  test "a name with a dash splits after the dash" do
    assert logo() =~ ~r/class="text-\[#F47A2A\]">U-<\/span>/
    assert logo() =~ ~r/class="text-gray-800">DO<\/span>/
  end

  test "a name with one capital letter is all gray" do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})

    assert logo() =~ ~r/class="text-gray-800">Acme<\/span>/
    refute logo() =~ "F47A2A"
  end

  test "the logo takes custom colors for pages with their own theme" do
    {:ok, _} = SiteVariables.update(%{"company_name" => "BigShift"})
    html = render_component(&UdoWeb.HeaderComponent.logo/1, %{first_class: "text-o-accentink", rest_class: ""})

    assert html =~ ~r/class="text-o-accentink">Big<\/span>/
    refute html =~ "F47A2A"
  end

  describe "short_address/1" do
    alias UdoWeb.HeaderComponent

    test "keeps the street line and shortens street words" do
      assert HeaderComponent.short_address("1010 Half Street Southeast, Washington, DC 20003") ==
               "1010 Half St SE"

      assert HeaderComponent.short_address("200 Massachusetts Avenue Northwest") == "200 Massachusetts Ave NW"
    end

    test "leaves other words and the placeholder alone" do
      assert HeaderComponent.short_address("Select Location") == "Select Location"
      assert HeaderComponent.short_address("Please input your address.") == "Please input your address."
      assert HeaderComponent.short_address(nil) == nil
    end
  end
end
