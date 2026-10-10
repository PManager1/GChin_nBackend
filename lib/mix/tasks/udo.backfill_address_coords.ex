defmodule Mix.Tasks.Udo.BackfillAddressCoords do
  @shortdoc "Geocodes saved addresses that have no coordinates"
  @moduledoc """
  Local wrapper for `Udo.Addresses.backfill_coordinates/1`.

      mix udo.backfill_address_coords

  Releases have no mix tasks; on gigalixir use `gigalixir ps:remote_console` and call
  `Udo.Addresses.backfill_coordinates()` there.
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl Mix.Task
  def run(_args), do: Udo.Addresses.backfill_coordinates()
end
