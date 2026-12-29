# AudioModeler

Hear what a real room does to sound — and tune it out with a DAW-grade EQ.

AudioModeler analyzes **room impulse responses (IRs)** and *auralizes* audio: it
convolves a dry source with a room's IR so you can hear that source as if it were
played in the space. You can then shape the sound with an interactive,
minimum-phase parametric EQ and compare the dry, in-room, and EQ'd results
side by side — or feed in your live microphone and hear the room in real time.

The entire signal chain (FFT convolution, biquad filtering, frequency analysis)
runs in Elixir on [Nx](https://github.com/elixir-nx/nx) with the
[EXLA](https://github.com/elixir-nx/nx/tree/main/exla) backend — no Python.

## Features

- **Impulse-response library** — bundled public, Creative-Commons room IRs
  (MIT environmental set, OpenAIR mausoleum and concert hall), downloadable with
  a single Mix task. Play any IR directly, or analyze its decay and spectrum.
- **Auralization** — pick a dry source (click train, drum groove, or your own
  upload) and hear it *dry*, *in the room*, and *in the room with your EQ*.
- **True biquad EQ** — minimum-phase peaking filters plus toggleable high-pass
  and low-pass, matching how a DAW EQ sounds. Every band has its own on/off,
  frequency, gain, and Q.
- **Interactive EQ graph** — a console-style curve where you **drag nodes** to
  set frequency (horizontal) and gain (vertical) and **scroll** over a node to
  change its Q, all with live magnitude-response feedback.
- **Live microphone auralization** — route your mic through the room IR and the
  EQ in the browser via the Web Audio API, updating the filter in real time.
- **Fast after the first run** — expensive analysis and renders are memoized in
  a DETS-backed store keyed by file fingerprint, and rooms are warmed
  concurrently on boot so the UI responds instantly.

## Getting started

Install dependencies and set up assets:

```sh
mix setup
```

Fetch the sample impulse responses (public, CC-licensed; skips files already
present, `--force` re-downloads):

```sh
mix ir.fetch_sample
```

Start the server:

```sh
mix phx.server          # or: iex -S mix phx.server
```

Then visit [`localhost:4000`](http://localhost:4000).

## Pages

| Route            | What it does                                                        |
| ---------------- | ------------------------------------------------------------------- |
| `/ir`            | Browse the IR library, play a room, see decay metrics.              |
| `/ir/frequency`  | Octave-band frequency analysis, EQ advice, and spectrogram.         |
| `/ir/auralize`   | Auralize a dry source through a room and tune the interactive EQ.   |

## How it works

- **Loading** (`AudioModeler.IR.Loader`) decodes WAV IRs to mono tensors.
- **Convolution** (`AudioModeler.Auralize`) FFTs the dry source and the IR,
  multiplies in the frequency domain, and inverse-FFTs to the wet signal.
- **EQ** (`AudioModeler.Biquad`) builds minimum-phase biquad coefficients
  (peaking, high-pass, low-pass) and applies them to the source *before* the
  room, so the EQ is what you'd actually dial in on the input.
- **Analysis** (`AudioModeler.IR.Profile`) computes decay (RT60-style) and
  octave-band energy to suggest corrective EQ bands.
- **Caching** (`AudioModeler.Store`) persists analysis and rendered audio to
  DETS, keyed by a `{size, mtime}` file fingerprint so replacing a file
  invalidates its entries. `AudioModeler.Warmer` precomputes rooms in parallel
  under a `DynamicSupervisor`.

The persistent cache lives under `priv/data/cache` and is regenerated at
runtime, so it is not tracked in version control.

## Testing

```sh
mix test            # unit, LiveView, and stream_data property tests
mix precommit       # format check, compile warnings-as-errors, and the suite
```

## Learn more about Phoenix

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
