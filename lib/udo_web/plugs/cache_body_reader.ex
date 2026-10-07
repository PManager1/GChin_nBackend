defmodule UdoWeb.Plugs.CacheBodyReader do
  @moduledoc """
  Keeps the raw request body for signed webhooks (Stripe, Supabase SMS hook),
  whose signatures are computed over the exact bytes sent (Plug.Parsers would
  otherwise consume them). Only those paths are cached.
  """

  @webhook_paths ["/api/v1/stripe/webhook", "/api/v1/auth/sms-hook"]

  def read_body(%Plug.Conn{request_path: path} = conn, opts) when path in @webhook_paths do
    with {:ok, body, conn} <- Plug.Conn.read_body(conn, opts) do
      {:ok, body, Plug.Conn.put_private(conn, :raw_body, (conn.private[:raw_body] || "") <> body)}
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)
end
