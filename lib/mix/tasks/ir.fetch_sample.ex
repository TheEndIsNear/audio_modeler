defmodule Mix.Tasks.Ir.FetchSample do
  @shortdoc "Downloads sample room impulse responses into priv/data/ir"

  @moduledoc """
  Downloads a set of public, Creative-Commons room impulse responses into
  `priv/data/ir`:

    * short environmental IRs from the MIT dataset (quick, 16 kHz), and
    * long, high-SNR rooms from OpenAIR (University of York, CC-BY) — a 15 s
      stereo mausoleum and a B-format concert hall — which give the high
      dynamic range needed for confident reverberation fits.

      $ mix ir.fetch_sample

  Files that already exist are skipped. Use `--force` to re-download them.
  """

  use Mix.Task

  @mit_base "https://huggingface.co/datasets/davidscripka/MIT_environmental_impulse_responses/resolve/main/16khz"
  @openair_base "https://webfiles.york.ac.uk/OPENAIR/IRs"

  # {url, destination filename}
  @samples [
    {"#{@mit_base}/h019_MITCampus_Atrium_1txts.wav", "h019_MITCampus_Atrium_1txts.wav"},
    {"#{@mit_base}/h047_Hallway_MIT_4txts.wav", "h047_Hallway_MIT_4txts.wav"},
    {"#{@mit_base}/h007_Bathroom_Small_41txts.wav", "h007_Bathroom_Small_41txts.wav"},
    {"#{@mit_base}/h005_Office_Small_44txts.wav", "h005_Office_Small_44txts.wav"},
    {"#{@mit_base}/h026_Gym_8txts.wav", "h026_Gym_8txts.wav"},
    {"#{@openair_base}/hamilton-mausoleum/stereo/hm2_000_ortf_48k.wav",
     "hamilton_mausoleum_stereo.wav"},
    {"#{@openair_base}/jack-lyons-concert-hall-university-york/b-format/rir_jack_lyons_lp2_96k.wav",
     "jack_lyons_concert_hall_bformat.wav"}
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, switches: [force: :boolean])
    force? = Keyword.get(opts, :force, false)

    Application.ensure_all_started(:req)

    dir = Path.join(File.cwd!(), "priv/data/ir")
    File.mkdir_p!(dir)

    Enum.each(@samples, fn {url, name} -> fetch(url, name, dir, force?) end)

    Mix.shell().info("Done. IR files are in #{dir}")
  end

  defp fetch(url, name, dir, force?) do
    dest = Path.join(dir, name)

    cond do
      File.exists?(dest) and not force? ->
        Mix.shell().info("• skip  #{name} (already present)")

      true ->
        Mix.shell().info("↓ fetch #{name}")

        case Req.get(url) do
          {:ok, %{status: 200, body: body}} ->
            File.write!(dest, body)

          {:ok, %{status: status}} ->
            Mix.shell().error("  failed #{name}: HTTP #{status}")

          {:error, reason} ->
            Mix.shell().error("  failed #{name}: #{inspect(reason)}")
        end
    end
  end
end
