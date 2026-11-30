defmodule TraceViewer.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      TraceViewerWeb.Telemetry,
      TraceViewer.Repo,
      {DNSCluster, query: Application.get_env(:trace_viewer, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: TraceViewer.PubSub},
      # Background imports, at most one per source (see TraceViewer.Imports)
      {Registry, keys: :unique, name: TraceViewer.ImportRegistry},
      {Task.Supervisor, name: TraceViewer.ImportSupervisor},
      # Start to serve requests, typically the last entry
      TraceViewerWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: TraceViewer.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    TraceViewerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
