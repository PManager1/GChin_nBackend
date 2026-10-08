defmodule Udo.Payments.Guard do
  @moduledoc """
  Refuses to start with a live Stripe secret key unless payments were turned
  on for real (`PAYMENTS_LIVE=true`). Live money can't happen by accident.

  A test/live mix-up between the secret and publishable keys is only logged:
  `Udo.Payments.publishable_key/1` then returns nil, so checkout answers 503
  instead of handing the apps a key that can't load the intent. The rest of
  the site stays up.
  """

  require Logger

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

  @doc """
  True when both keys are set and one is test while the other is live. A missing,
  blank or unrecognised key is "not configured", not a mismatch.
  """
  def key_mode_mismatch?(secret, publishable) do
    with s when s != nil <- mode(secret, ["sk_", "rk_"]),
         p when p != nil <- mode(publishable, ["pk_"]) do
      s != p
    else
      _ -> false
    end
  end

  @doc "Logs a test/live key mix-up (modes only, never the keys). Never raises."
  def warn_key_mismatch(stripe \\ Application.get_env(:udo, :stripe, [])) do
    secret = stripe[:secret_key]
    publishable = stripe[:publishable_key]

    if key_mode_mismatch?(secret, publishable) do
      Logger.error(
        "[payments] STRIPE_SECRET_KEY is a #{mode(secret, ["sk_", "rk_"])} key but STRIPE_PUBLISHABLE_KEY is " <>
          "#{mode(publishable, ["pk_"])}. Checkout is off (503) until both come from the same Stripe account and mode."
      )
    end

    :ok
  end

  defp mode(key, prefixes) when is_binary(key) do
    Enum.find_value(prefixes, fn prefix ->
      cond do
        String.starts_with?(key, prefix <> "test_") -> :test
        String.starts_with?(key, prefix <> "live_") -> :live
        true -> nil
      end
    end)
  end

  defp mode(_key, _prefixes), do: nil
end
