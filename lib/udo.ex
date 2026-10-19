defmodule Udo do
  @moduledoc """
  Udo keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @doc """
  Support address shown to customers (set in config/config.exs, not an env var).
  nil while it's still the placeholder, so no one sees a fake address.
  """
  def support_email do
    email = Application.get_env(:udo, :support_email)
    if is_binary(email) and not String.contains?(email, "CHANGE-ME"), do: email
  end
end
