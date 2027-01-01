defmodule AudioModelerWeb.Telemetry do
  use Supervisor
  import Telemetry.Metrics

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children = [
      # Telemetry poller will execute the given period measurements
      # every 10_000ms. Learn more here: https://telemetry-metrics.hexdocs.pm
      {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
      # Add reporters as children of your supervision tree.
      # {Telemetry.Metrics.ConsoleReporter, metrics: metrics()}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  def metrics do
    [
      # Phoenix Metrics
      summary("phoenix.endpoint.start.system_time",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.endpoint.stop.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.start.system_time",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration",
        unit: {:native, :millisecond}
      ),
      sum("phoenix.socket_drain.count"),

      # UI interactions
      counter("audio_modeler.ui.interaction.count",
        tags: [:page, :action, :element]
      ),

      # IR characterization
      summary("audio_modeler.ir.characterize.stop.duration",
        tags: [:name],
        unit: {:native, :millisecond}
      ),
      summary("audio_modeler.ir.frequency_characterize.stop.duration",
        tags: [:name],
        unit: {:native, :millisecond}
      ),
      summary("audio_modeler.ir.eq_characterize.stop.duration",
        tags: [:name],
        unit: {:native, :millisecond}
      ),
      counter("audio_modeler.ir.characterize.exception.duration",
        tags: [:name]
      ),

      # Auralize rendering and preparation
      summary("audio_modeler.auralize.prepare.stop.duration",
        tags: [:file, :source],
        unit: {:native, :millisecond}
      ),
      summary("audio_modeler.auralize.render.stop.duration",
        tags: [:file, :source, :variant],
        unit: {:native, :millisecond}
      ),
      counter("audio_modeler.auralize.prepare.exception.duration",
        tags: [:file, :source]
      ),
      counter("audio_modeler.auralize.render.exception.duration",
        tags: [:file, :source, :variant]
      ),
      summary("phoenix.channel_joined.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.channel_handled_in.duration",
        tags: [:event],
        unit: {:native, :millisecond}
      ),

      # VM Metrics
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total"),
      summary("vm.total_run_queue_lengths.cpu"),
      summary("vm.total_run_queue_lengths.io")
    ]
  end

  defp periodic_measurements do
    [
      # A module, function and arguments to be invoked periodically.
      # This function must call :telemetry.execute/3 and a metric must be added above.
      # {AudioModelerWeb, :count_users, []}
    ]
  end
end
