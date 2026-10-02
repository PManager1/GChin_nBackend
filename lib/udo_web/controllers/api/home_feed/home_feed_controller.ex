defmodule UdoWeb.Api.HomeFeedController do
  use UdoWeb, :controller

  # GET /api/v1/homefeed?category=all|food|drinks&filterByActivePolygons=true&tag=coffee
  def index(conn, params) do
    render(conn, :index, feed: Udo.HomeFeed.get_feed(params))
  end
end
