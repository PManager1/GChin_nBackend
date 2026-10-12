defmodule UdoWeb.Api.TalkToJayController do
  @moduledoc """
  POST /api/v1/talk-to-jay (public): the Talk to Jay widget (UdoWeb.TalkToJay).
  Body: {name, phone, page, kind, website}. `website` is a honeypot: people never see it.
  All the work is in Udo.Leads.request_call/1. Answers right away (the text goes in
  the background); the widget starts its timer only on 200.
  """
  use UdoWeb, :controller

  @busy "Couldn't reach Jay. Please call or email us."

  def create(conn, params) do
    ip = client_ip(conn)

    if present?(params["website"]) do
      # A bot filled the hidden field: look sent, save and text nothing.
      Udo.Leads.hit_ip(ip)
      json(conn, %{ok: true})
    else
      attrs = %{
        name: params["name"],
        phone: params["phone"],
        page: params["page"],
        kind: params["kind"],
        ip: ip
      }

      case Udo.Leads.request_call(attrs) do
        {:ok, _lead_or_repeat} -> json(conn, %{ok: true})
        {:error, :invalid, message} -> reply(conn, 422, message)
        {:error, :limited} -> reply(conn, 429, "Too many requests. Please call or email us.")
        {:error, _capped_or_unavailable} -> reply(conn, 503, @busy)
      end
    end
  end

  defp reply(conn, status, message),
    do: conn |> put_status(status) |> json(%{ok: false, error: message})

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  # gigalixir's router adds the visitor's IP as the last x-forwarded-for value.
  defp client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [value | _] -> value |> String.split(",") |> List.last() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end
