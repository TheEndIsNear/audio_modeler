defmodule Mix.Tasks.Ir.FetchSample do
  @shortdoc "Downloads sample room impulse responses into priv/data/ir"

  @moduledoc """
  Downloads a small set of public, Creative-Commons room impulse responses
  from the MIT environmental IR dataset into `priv/data/ir`.

      $ mix ir.fetch_sample

  Files that already exist are skipped. Use `--force` to re-download them.
  """

  use Mix.Task

  @base "https://huggingface.co/datasets/davidscripka/MIT_environmental_impulse_responses/resolve/main/16khz"

  @samples [
    "h019_MITCampus_Atrium_1txts.wav",
    "h047_Hallway_MIT_4txts.wav",
    "h007_Bathroom_Small_41txts.wav",
    "h005_Office_Small_44txts.wav",
    "h026_Gym_8txts.wav"
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, switches: [force: :boolean])
    force? = Keyword.get(opts, :force, false)

    Application.ensure_all_started(:req)

    dir = Path.join(File.cwd!(), "priv/data/ir")
    File.mkdir_p!(dir)

    Enum.each(@samples, fn file -> fetch(file, dir, force?) end)

    Mix.shell().info("Done. IR files are in #{dir}")
  end

  defp fetch(file, dir, force?) do
    dest = Path.join(dir, file)

    cond do
      File.exists?(dest) and not force? ->
        Mix.shell().info("• skip  #{file} (already present)")

      true ->
        url = "#{@base}/#{file}"
        Mix.shell().info("↓ fetch #{file}")

        case Req.get(url) do
          {:ok, %{status: 200, body: body}} ->
            File.write!(dest, body)

          {:ok, %{status: status}} ->
            Mix.shell().error("  failed #{file}: HTTP #{status}")

          {:error, reason} ->
            Mix.shell().error("  failed #{file}: #{inspect(reason)}")
        end
    end
  end
end
