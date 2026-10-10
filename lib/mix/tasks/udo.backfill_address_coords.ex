defmodule Mix.Tasks.Udo.BackfillAddressCoords do
  @shortdoc "Geocodes saved addresses that have no coordinates"
  @moduledoc """
  Local wrapper for `Udo.Release.backfill_address_coordinates/0`.

      mix udo.backfill_address_coords
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl Mix.Task
  # FIX (real bug): Udo.Release.backfill_address_coordinates/0 does not exist. Build it in lib/udo/release.ex: start the app, load addresses with nil latitude/longitude, call Udo.Address.Addresses.ensure_coordinates/1 on each, print and return %{updated: n, failed: m}. (Also fixes the failing test in test/udo/address_zone_test.exs.)
  def run(_args), do: Udo.Release.backfill_address_coordinates()
end
