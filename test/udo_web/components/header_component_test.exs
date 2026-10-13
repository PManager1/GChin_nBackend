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
end
