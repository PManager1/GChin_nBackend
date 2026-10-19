defmodule Udo.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Never take real money by accident (raises on a live key without PAYMENTS_LIVE=true).
    Udo.Payments.Guard.check!()
    # A test/live key mix-up only turns checkout off (503), never the site.
    Udo.Payments.Guard.warn_key_mismatch()
    # In-memory route lines for offer popups (saves Google lookups).
    Udo.Orders.init_offer_routes()
    # In-memory tax answers (Udo.Payments.calculate_tax/3), so a page and its hold share one.
    Udo.Payments.init_tax_cache()
    Udo.Payments.check_tax_behavior!()
    # In-memory spam/cost limits for the Talk to Jay widget (Udo.Leads).
    Udo.Leads.init_limits()
    # In-memory SMS rate limits (Udo.Auth); old windows dropped every 10 minutes.
    Udo.Auth.init_rate_limits()
    {:ok, _} = :timer.apply_interval(:timer.minutes(10), Udo.Auth, :sweep_rate_limits, [])
    # In-memory spam limits for contact emails (Udo.Mailer.notify_admin/4).
    Udo.Mailer.init_limits()
    # "Already tried" marks for linking drivers when they go online (Udo.Referrals).
    Udo.Referrals.init_driver_ref_tried()

    children =
      [
        UdoWeb.Telemetry,
        Udo.Repo,
        {DNSCluster, query: Application.get_env(:udo, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Udo.PubSub},
        {Task.Supervisor, name: Udo.TaskSupervisor},
        # Site-wide values (company name, ...) kept in memory, reloaded every minute.
        Udo.SiteVariables,
        # Start a worker by calling: Udo.Worker.start_link(arg)
        # {Udo.Worker, arg},
        # Start to serve requests, typically the last entry
        UdoWeb.Endpoint
      ] ++ Udo.Push.children() ++ sweeper()

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Udo.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp sweeper,
    do: if(Application.get_env(:udo, :sweeper, false), do: [Udo.Picking.Sweeper], else: [])

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    UdoWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
