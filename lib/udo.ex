defmodule Udo do
  @moduledoc """
  Udo keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @doc "Brand name for customer-facing text. Set with COMPANY_NAME (config/runtime.exs)."
  def company_name, do: Application.get_env(:udo, :company_name, "BigShift")
end
