defmodule UdoWeb.SessionController do
  use UdoWeb, :controller

  def create(conn, %{"login_token" => login_token} = params) do
    case Udo.Auth.exchange_login_token(login_token) do
      {:ok, user} ->
        conn
        |> put_session(:user_token, Udo.Auth.generate_session_token(user))
        |> configure_session(renew: true)
        |> redirect(to: safe_return_to(params["return_to"]) || home_for(user))

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Login session expired, please try again.")
        |> redirect(to: ~p"/")
    end
  end

  # "Switch account" in the /merchant setup box logs out and comes back to the same link.
  def delete(conn, params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: safe_return_to(params["return_to"]) || ~p"/")
  end

  # Where a login lands: restaurant owners (anyone with a brand, approved or not) on /merchant,
  # everyone else on the home page.
  defp home_for(user), do: if(Udo.Brands.owned_brand(user), do: ~p"/merchant", else: ~p"/")

  @doc """
  A `return_to` that stays on this site, or nil: starts with "/", not "//" or "/\\" (browsers
  read both as another site), no control characters, and no host or scheme once parsed.
  """
  def safe_return_to("/" <> _ = path) do
    cond do
      String.starts_with?(path, ["//", "/\\"]) -> nil
      String.match?(path, ~r/[[:cntrl:]]/) -> nil
      match?(%URI{host: nil, scheme: nil}, URI.parse(path)) -> path
      true -> nil
    end
  end

  def safe_return_to(_path), do: nil
end
