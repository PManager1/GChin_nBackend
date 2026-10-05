defmodule Udo.ServiceArea.Copy do
  @moduledoc """
  Customer-facing text for the service-area check. Shared by the web address
  modal and the API error JSON so iOS/Android can show the same wording.
  """

  @launch_area "Washington, DC"

  def launch_area, do: @launch_area

  def out_of_zone_message(city) when is_binary(city) and city != "",
    do: "We're not in #{city} yet"

  def out_of_zone_message(_city), do: "We're not in your area yet"

  def out_of_zone_body,
    do:
      "We're starting in #{@launch_area} and expanding soon. Want us to let you know when we arrive?"

  def paused_heading, do: "We're paused for now"

  def paused_message,
    do: "We're not taking orders right now. Want us to let you know when we're back?"

  def joined_message, do: "You're on the list. We'll reach out when we launch near you."

  def already_message(city) when is_binary(city) and city != "",
    do: "You're already on the list for #{city}"

  def already_message(_city), do: "You're already on the list for this area"

  def geocode_failed_message, do: "We couldn't verify that address. Please try again."
end
