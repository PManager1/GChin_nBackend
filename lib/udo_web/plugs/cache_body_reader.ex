defmodule UdoWeb.Plugs.CacheBodyReader do
  @moduledoc """
  Keeps the raw request body for the Stripe webhook, whose signature is computed
  over the exact bytes Stripe sent (Plug.Parsers would otherwise consume them).
  Only that path is cached.
  """

  @webhook_path "/api/v1/stripe/webhook"

  def read_body(%Plug.Conn{request_path: @webhook_path} = conn, opts) do
    with {:ok, body, conn} <- Plug.Conn.read_body(conn, opts) do
      {:ok, body, Plug.Conn.put_private(conn, :raw_body, (conn.private[:raw_body] || "") <> body)}
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)
end
