defmodule AudioModeler.Biquad do
  @moduledoc """
  RBJ "Audio EQ Cookbook" biquad filters used by the auralization EQ so it
  matches a DAW/console channel strip: exact minimum-phase transfer functions
  (magnitude *and* phase) for peaking bands plus switchable high-pass and
  low-pass filters.

  An EQ *spec* is an `AudioModeler.Filter.Spec`:

      %AudioModeler.Filter.Spec{
        bands: [%AudioModeler.Filter.Band{center: 250, gain_db: -3.0, q: 1.4}],
        hpf: 80.0,
        lpf: nil
      }

  `spec_coefficients/2` turns a spec into a list of `{b0, b1, b2, a0, a1, a2}`
  biquad coefficient tuples (one per active filter). The audio renderer builds
  the complex frequency response from these; `magnitude_db/3` gives the composite
  magnitude for drawing the matching EQ curve.
  """

  @default_fs 48_000
  # Butterworth Q for the high/low-pass filters (maximally flat, 12 dB/oct).
  @filter_q 0.7071067811865476

  @doc "Reference sample rate used for drawing EQ curves."
  def default_fs, do: @default_fs

  @doc "Butterworth Q used for the high/low-pass filters."
  def filter_q, do: @filter_q

  @doc "Peaking-EQ biquad coefficients for `gain_db` at `f0` with quality `q`."
  @spec peaking(number(), number(), number(), number()) :: tuple()
  def peaking(gain_db, f0, q, fs) do
    a = :math.pow(10.0, gain_db / 40.0)
    {cos_w0, alpha} = omega(f0, q, fs)

    {1.0 + alpha * a, -2.0 * cos_w0, 1.0 - alpha * a, 1.0 + alpha / a, -2.0 * cos_w0,
     1.0 - alpha / a}
  end

  @doc "2nd-order high-pass (low-cut) biquad coefficients."
  @spec highpass(number(), number(), number()) :: tuple()
  def highpass(f0, q, fs) do
    {cos_w0, alpha} = omega(f0, q, fs)
    base = (1.0 + cos_w0) / 2.0

    {base, -(1.0 + cos_w0), base, 1.0 + alpha, -2.0 * cos_w0, 1.0 - alpha}
  end

  @doc "2nd-order low-pass (high-cut) biquad coefficients."
  @spec lowpass(number(), number(), number()) :: tuple()
  def lowpass(f0, q, fs) do
    {cos_w0, alpha} = omega(f0, q, fs)
    base = (1.0 - cos_w0) / 2.0

    {base, 1.0 - cos_w0, base, 1.0 + alpha, -2.0 * cos_w0, 1.0 - alpha}
  end

  defp omega(f0, q, fs) do
    w0 = 2.0 * :math.pi() * f0 / fs
    {:math.cos(w0), :math.sin(w0) / (2.0 * q)}
  end

  @doc """
  Builds the list of biquad coefficient tuples for an EQ `spec` at sample rate
  `fs`: one peaking filter per *enabled* band, plus the high-pass and low-pass
  filters when their cutoff is set.

  A band is enabled unless it carries `on: false`, so individual bands can be
  bypassed without being removed.
  """
  @spec spec_coefficients(AudioModeler.Filter.Spec.t(), number()) :: [tuple()]
  def spec_coefficients(%AudioModeler.Filter.Spec{} = spec, fs \\ @default_fs) do
    bands = Enum.filter(spec.bands, & &1.on)
    hpf = spec.hpf
    lpf = spec.lpf

    peaks = Enum.map(bands, fn b -> peaking(b.gain_db, b.center, b.q, fs) end)
    peaks = if hpf, do: [highpass(hpf, @filter_q, fs) | peaks], else: peaks
    if lpf, do: [lowpass(lpf, @filter_q, fs) | peaks], else: peaks
  end

  @doc """
  Composite magnitude (dB) at `freq` for a list of biquad coefficient tuples in
  cascade, evaluated at sample rate `fs`.
  """
  @spec magnitude_db([tuple()], number(), number()) :: float()
  def magnitude_db(coeffs_list, freq, fs \\ @default_fs) do
    Enum.reduce(coeffs_list, 0.0, fn coeffs, acc ->
      acc + coeff_magnitude_db(coeffs, freq, fs)
    end)
  end

  defp coeff_magnitude_db({b0, b1, b2, a0, a1, a2}, freq, fs) do
    w = 2.0 * :math.pi() * freq / fs
    cos_w = :math.cos(w)
    sin_w = :math.sin(w)
    cos_2w = :math.cos(2.0 * w)
    sin_2w = :math.sin(2.0 * w)

    num_re = b0 + b1 * cos_w + b2 * cos_2w
    num_im = -(b1 * sin_w + b2 * sin_2w)
    den_re = a0 + a1 * cos_w + a2 * cos_2w
    den_im = -(a1 * sin_w + a2 * sin_2w)

    mag_sq = (num_re * num_re + num_im * num_im) / (den_re * den_re + den_im * den_im)
    10.0 * :math.log10(max(mag_sq, 1.0e-20))
  end
end
