defmodule UdoWeb.StorePath do
  @moduledoc """
  Which store page a brand opens on: restaurants and local businesses get
  /store/:id (no category ribbon), everything else gets the grocery /gstore/:id.
  """
  use UdoWeb, :verified_routes

  @food_types ~w(restaurant localBusiness)

  def food_store?(brand_type), do: brand_type in @food_types

  def path(brand_id, brand_type) do
    if food_store?(brand_type), do: ~p"/store/#{brand_id}", else: ~p"/gstore/#{brand_id}"
  end
end
