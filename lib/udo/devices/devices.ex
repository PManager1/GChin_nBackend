defmodule Udo.Devices do
  @moduledoc """
  Push-notification device tokens, one row per logged-in device.

  Each row points at the login session (`user_tokens`) it was registered under,
  so logging out (which deletes the session) removes the device as well.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Accounts.UserToken
  alias Udo.Devices.DeviceToken

  @doc """
  Saves (or moves) a device token for the session identified by `session_token`.
  Upserts on the device token, so a phone that logs in as someone else moves to the new user.
  """
  def register(user, session_token, token, platform, app) do
    case Repo.get_by(UserToken, token: session_token) do
      nil ->
        {:error, :session_not_found}

      %UserToken{id: user_token_id} ->
        %DeviceToken{}
        |> DeviceToken.changeset(%{
          token: token,
          platform: platform,
          app: app,
          user_id: user.id,
          user_token_id: user_token_id
        })
        |> Repo.insert(
          on_conflict: {:replace, [:user_id, :user_token_id, :platform, :app, :updated_at]},
          conflict_target: :token,
          returning: true
        )
    end
  end

  @doc """
  Devices running the Pro app, with an unexpired session, whose user is a provider
  (`is_provider` flag or a "provider" role, same rule as `Udo.Messages.provider?/1`).
  `online_only: true` keeps only providers whose Online switch is on (offers).
  """
  def provider_pro_devices(opts \\ []) do
    now = DateTime.utc_now()

    from(d in DeviceToken,
      join: t in UserToken,
      on: t.id == d.user_token_id,
      join: p in Udo.Admin.AdminProfile,
      on: p.id == d.user_id,
      where: d.app == "pro" and t.expires_at > ^now,
      where:
        p.is_provider == true or
          fragment("EXISTS (SELECT 1 FROM unnest(?) AS r WHERE lower(r) = 'provider')", p.roles),
      where: p.is_online == true or not ^Keyword.get(opts, :online_only, false),
      # free_only: skip workers busy with an order (Udo.Orders.busy?/1).
      where:
        not ^Keyword.get(opts, :free_only, false) or
          fragment(
            "NOT EXISTS (SELECT 1 FROM orders o WHERE o.shopper_id = ? AND o.status = ANY(?))",
            p.id,
            ^Udo.Orders.busy_statuses()
          ),
      select: %{token: d.token, platform: d.platform}
    )
    |> skip_declined(Keyword.get(opts, :declined_order))
    |> Repo.all()
  end

  # declined_order: skip workers who tapped ✕ on that order in the last 15 minutes.
  defp skip_declined(query, nil), do: query

  defp skip_declined(query, order_id) do
    cutoff = Udo.Orders.decline_cutoff()

    where(
      query,
      [_d, _t, p],
      fragment(
        "NOT EXISTS (SELECT 1 FROM offer_declines x WHERE x.worker_id = ? AND x.order_id = ? AND x.declined_at > ?)",
        p.id,
        type(^order_id, :binary_id),
        type(^cutoff, :utc_datetime)
      )
    )
  end

  @doc "One user's devices for an app (\"pro\" or \"udo\") with an unexpired session."
  def user_devices(user_id, app) do
    now = DateTime.utc_now()

    from(d in DeviceToken,
      join: t in UserToken,
      on: t.id == d.user_token_id,
      where: d.user_id == ^user_id and d.app == ^app and t.expires_at > ^now,
      select: %{token: d.token, platform: d.platform}
    )
    |> Repo.all()
  end

  @doc "Removes a token Apple/Firebase reported as no longer valid."
  def delete_by_token(token) do
    from(d in DeviceToken, where: d.token == ^token) |> Repo.delete_all()
  end
end
