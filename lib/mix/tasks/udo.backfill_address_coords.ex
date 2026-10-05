defmodule Mix.Tasks.Udo.BackfillAddressCoords do
  @shortdoc "Geocodes saved addresses that have no coordinates"
  @moduledoc """
  Local wrapper for `Udo.Release.backfill_address_coordinates/0`.

      mix udo.backfill_address_coords
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl Mix.Task
  def run(_args), do: Udo.Release.backfill_address_coordinates()
end
