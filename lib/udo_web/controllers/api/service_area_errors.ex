defmodule UdoWeb.Api.ServiceAreaErrors do
  @moduledoc """
  JSON for service-area failures on address save and checkout. Always a 422 with
  an `error` code the apps can switch on, plus the same `message` text the web
  modal shows (from Udo.ServiceArea.Copy), so old builds can display it as-is.

      {"error": "out_of_zone", "city": "Baltimore", "message": "We're not in Baltimore yet"}
      {"error": "service_paused", "message": "We're not taking orders right now. ..."}
      {"error": "geocode_failed", "message": "We couldn't verify that address. ..."}
  """
  import Plug.Conn, only: [put_status: 2]
  import Phoenix.Controller, only: [json: 2]

  alias Udo.ServiceArea.Copy

  @doc "True for the errors this module renders."
  def handles?({:out_of_zone, _place}), do: true
  def handles?(reason), do: reason in [:paused, :geocode_failed]

  def render(conn, {:out_of_zone, place}) do
    city = place[:city]

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      error: "out_of_zone",
      city: city,
      zip: place[:zip],
      message: Copy.out_of_zone_message(city),
      detail: Copy.out_of_zone_body()
    })
  end

  def render(conn, :paused) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "service_paused", message: Copy.paused_message()})
  end

  def render(conn, :geocode_failed) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "geocode_failed", message: Copy.geocode_failed_message()})
  end
end
