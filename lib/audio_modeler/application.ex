defmodule AudioModeler.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    AudioModeler.Auralize.init_cache()

    children = [
      AudioModelerWeb.Telemetry,
      AudioModeler.Store,
      {Registry, keys: :unique, name: AudioModeler.WarmRegistry},
      {DynamicSupervisor, name: AudioModeler.WarmSupervisor, strategy: :one_for_one},
      {DNSCluster, query: Application.get_env(:audio_modeler, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: AudioModeler.PubSub},
      # Start a worker by calling: AudioModeler.Worker.start_link(arg)
      # {AudioModeler.Worker, arg},
      # Start to serve requests, typically the last entry
      AudioModelerWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: AudioModeler.Supervisor]
    result = Supervisor.start_link(children, opts)

    if Application.get_env(:audio_modeler, :warm_on_start, true) do
      AudioModeler.Warmer.warm_all_async()
    end

    result
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    AudioModelerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
