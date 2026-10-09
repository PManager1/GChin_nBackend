defmodule Udo do
  @moduledoc """
  Udo keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @doc "Brand name for customer-facing text. Set with COMPANY_NAME (config/runtime.exs)."
  def company_name, do: Application.get_env(:udo, :company_name, "BigShift")

  @doc """
  Support address shown to customers (set in config/config.exs, not an env var).
  nil while it's still the placeholder, so no one sees a fake address.
  """
  def support_email do
    email = Application.get_env(:udo, :support_email)
    if is_binary(email) and not String.contains?(email, "CHANGE-ME"), do: email
  end
end


  # grocery_fee: System.get_env("GROCERY_FEE", "1.00"),
  # restaurant_fee: System.get_env("RESTAURANT_FEE", "0.50")
