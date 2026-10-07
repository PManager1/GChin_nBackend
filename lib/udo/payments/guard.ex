defmodule Udo.Payments.Guard do
  @moduledoc """
  Refuses to start with a live Stripe secret key unless payments were turned
  on for real (`PAYMENTS_LIVE=true`). Live money can't happen by accident.
  """

  def check!(key \\ Application.get_env(:udo, :stripe, [])[:secret_key], live? \\ System.get_env("PAYMENTS_LIVE")) do
    case check(key, live?) do
      :ok ->
        :ok

      {:error, message} ->
        raise message
    end
  end

  def check("sk_live_" <> _, "true"), do: :ok
  def check("rk_live_" <> _, "true"), do: :ok

  def check(<<prefix::binary-size(8), _::binary>>, _live?) when prefix in ["sk_live_", "rk_live_"],
    do: {:error, "STRIPE_SECRET_KEY is a live key. Use a test key (sk_test_…), or set PAYMENTS_LIVE=true to take real payments."}

  def check(_key, _live?), do: :ok
end
