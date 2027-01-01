defmodule AudioModeler.Auralize.Synth do
  @moduledoc """
  Generates short, anechoic ("dry") test signals used to audition a room.

  Signals are synthesized procedurally with Nx at the requested sample rate so
  they always match the impulse response they will be convolved with. Two
  sources are provided:

    * `:clicks` – a broadband click train that lays bare the reverberation tail
      between hits, plus a soft low thump to expose low-frequency build-up.
    * `:groove` – a simple kick/snare/hat pattern, musical material that reveals
      both boominess and clarity (and how the EQ helps).
  """

  alias AudioModeler.Auralize.SourceDescription

  @dur 4.0

  @sources [
    %SourceDescription{
      id: "clicks",
      name: "Click train",
      desc: "Broadband ticks — best for hearing the reverb tail."
    },
    %SourceDescription{
      id: "groove",
      name: "Drum groove",
      desc: "Kick/snare/hats — reveals boom and clarity."
    }
  ]

  @doc "Available dry sources."
  @spec sources() :: [SourceDescription.t()]
  def sources, do: @sources

  @doc "Returns true if `id` names a known source."
  @spec valid?(String.t()) :: boolean()
  def valid?(id), do: Enum.any?(@sources, &(&1.id == id))

  @doc "Synthesizes the dry source `id` at `sample_rate`, returning a 1-D f32 tensor."
  @spec signal(String.t(), pos_integer()) :: Nx.Tensor.t()
  def signal("clicks", sr), do: clicks(sr)
  def signal("groove", sr), do: groove(sr)

  defp clicks(sr) do
    n = round(@dur * sr)
    t = time_vector(n, sr)
    noise = noise(n, 1)

    events = Nx.tensor([0.1, 0.9, 1.7, 2.5, 3.3], type: :f32)

    tick = Nx.multiply(noise, envelope(t, events, 0.015))
    thump = Nx.multiply(sine(t, 70.0), envelope(t, events, 0.09))

    Nx.add(Nx.multiply(tick, 0.9), Nx.multiply(thump, 0.5))
    |> normalize()
  end

  defp groove(sr) do
    n = round(@dur * sr)
    t = time_vector(n, sr)

    kick_t = Nx.tensor([0.0, 1.0, 2.0, 3.0], type: :f32)
    snare_t = Nx.tensor([0.5, 1.5, 2.5, 3.5], type: :f32)
    hat_t = Nx.tensor(Enum.map(0..15, &(&1 * 0.25)), type: :f32)

    kick = Nx.multiply(sine(t, 55.0), envelope(t, kick_t, 0.12))
    snare = Nx.multiply(noise(n, 7), envelope(t, snare_t, 0.10))
    hats = Nx.multiply(noise(n, 13), envelope(t, hat_t, 0.015))

    kick
    |> Nx.multiply(1.0)
    |> Nx.add(Nx.multiply(snare, 0.6))
    |> Nx.add(Nx.multiply(hats, 0.25))
    |> normalize()
  end

  defp time_vector(n, sr), do: Nx.multiply(Nx.iota({n}, type: :f32), 1.0 / sr)

  defp sine(t, freq), do: Nx.sin(Nx.multiply(t, 2.0 * :math.pi() * freq))

  defp noise(n, seed) do
    key = Nx.Random.key(seed)
    {noise, _} = Nx.Random.normal(key, shape: {n}, type: :f32)
    noise
  end

  # Sum of exponentially decaying envelopes triggered at each event time.
  defp envelope(t, events, tau) do
    t_col = Nx.reshape(t, {:auto, 1})
    ev_row = Nx.reshape(events, {1, :auto})
    delta = Nx.subtract(t_col, ev_row)

    active = Nx.as_type(Nx.greater_equal(delta, 0.0), :f32)

    # Clamp to >= 0 before the exponential so pre-event samples can't overflow
    # (exp of a large positive number) and produce NaN when masked.
    decay =
      delta
      |> Nx.max(0.0)
      |> Nx.divide(-tau)
      |> Nx.exp()

    decay
    |> Nx.multiply(active)
    |> Nx.sum(axes: [1])
  end

  defp normalize(sig) do
    peak = sig |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)
    Nx.multiply(sig, 0.9 / peak)
  end
end
