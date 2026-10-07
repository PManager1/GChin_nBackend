defmodule UdoWeb.Api.PaymentErrors do
  @moduledoc "JSON for payment refusals at checkout. The app shows `message` as is."

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  def handles?(:payment_required), do: true
  def handles?(:payment_user_mismatch), do: true
  def handles?({:payment_not_authorized, _status}), do: true
  def handles?({:payment_amount_mismatch, _held, _expected}), do: true
  def handles?({:payment_unavailable, _reason}), do: true
  def handles?(_), do: false

  def render(conn, reason) do
    {status, code, message} = describe(reason)
    conn |> put_status(status) |> json(%{error: code, message: message})
  end

  defp describe(:payment_required),
    do: {402, "payment_required", "Add a card to place this order."}

  defp describe({:payment_not_authorized, _}),
    do: {402, "payment_not_authorized", "Your card wasn't authorized. Try again or use another card."}

  defp describe({:payment_amount_mismatch, _, _}),
    do: {409, "payment_amount_mismatch", "Your order changed. Please review it and pay again."}

  defp describe(:payment_user_mismatch),
    do: {403, "payment_user_mismatch", "This payment belongs to another account."}

  defp describe({:payment_unavailable, _}),
    do: {503, "payment_unavailable", "Payments are unavailable right now. Please try again shortly."}
end
