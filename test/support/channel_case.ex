defmodule UdoWeb.ChannelCase do
  @moduledoc """
  Test case for Phoenix channels (UdoWeb.UserSocket / ChatChannel), with the SQL sandbox.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      import Phoenix.ChannelTest
      import UdoWeb.ChannelCase

      # The default endpoint for testing
      @endpoint UdoWeb.Endpoint
    end
  end

  setup tags do
    Udo.DataCase.setup_sandbox(tags)
    :ok
  end
end
