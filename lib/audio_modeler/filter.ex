defmodule AudioModeler.Filter do
  @moduledoc "Structured types for parametric EQ bands and filter specifications."

  defmodule Band do
    @moduledoc """
    A peaking EQ band.

    `center` is in Hz, `gain_db` is in decibels, and `q` controls bandwidth.
    `id` is used by LiveView editors, `reason` describes an analysis result,
    and `on` indicates whether the band participates in rendering.

    ## Examples

        iex> %AudioModeler.Filter.Band{center: 250, gain_db: -3.0, q: 1.4}
        %AudioModeler.Filter.Band{center: 250, gain_db: -3.0, q: 1.4, id: nil, reason: nil, on: true}

    """
    @enforce_keys [:center, :gain_db, :q]
    defstruct [:id, :center, :gain_db, :q, :reason, on: true]

    @type t :: %__MODULE__{
            id: pos_integer() | nil,
            center: pos_integer(),
            gain_db: float(),
            q: float(),
            reason: String.t() | nil,
            on: boolean()
          }
  end

  defmodule Cut do
    @moduledoc """
    A switchable high-pass or low-pass filter cutoff.

    `freq` is in Hz and `on` controls whether the cutoff is applied.

    ## Examples

        iex> %AudioModeler.Filter.Cut{freq: 80.0, on: true}
        %AudioModeler.Filter.Cut{freq: 80.0, on: true}

    """
    @enforce_keys [:freq]
    defstruct [:freq, on: false]

    @type t :: %__MODULE__{freq: float(), on: boolean()}
  end

  defmodule Spec do
    @moduledoc """
    A complete EQ specification: peaking bands plus optional cut filters.

    `hpf` and `lpf` are cutoff frequencies in Hz, or `nil` when disabled.

    ## Examples

        iex> %AudioModeler.Filter.Spec{hpf: 80.0, lpf: 16_000.0}
        %AudioModeler.Filter.Spec{bands: [], hpf: 80.0, lpf: 16000.0}

        iex> AudioModeler.Filter.Spec.new(bands: [], hpf: 80.0)
        %AudioModeler.Filter.Spec{bands: [], hpf: 80.0, lpf: nil}

    """
    defstruct bands: [], hpf: nil, lpf: nil

    @type t :: %__MODULE__{
            bands: [Band.t()],
            hpf: float() | nil,
            lpf: float() | nil
          }

    @spec new(keyword()) :: t()
    def new(opts \\ []) do
      %__MODULE__{
        bands: Keyword.get(opts, :bands, []),
        hpf: Keyword.get(opts, :hpf),
        lpf: Keyword.get(opts, :lpf)
      }
    end
  end
end
