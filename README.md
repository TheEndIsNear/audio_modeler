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

## Using the app

You do not need to understand FFTs, impulse responses, or biquads to get started.
The app has three main pages.

### 1. Explore a room

Open `/ir` to browse the available impulse responses.

1. Select a room from the left-hand list.
2. Press play on **Listen to the impulse response** to hear the room response.
3. Read the overview cards for reverb time, clarity, and centre time.
4. Upload a WAV impulse response with **Upload IR** if you have a room measurement.

A long, gradual tail usually means a more reverberant room. A strong early peak
followed by a short decay is generally a drier room.

### 2. See the frequency analysis

Open `/ir/frequency` or click **View frequency analysis & EQ suggestions**.

- The octave-band chart shows which frequencies decay more slowly or carry more energy.
- The EQ panel explains why particular frequency bands are suggested for reduction.
- The spectrogram shows how frequency energy changes over time; brighter areas mean more energy.
- The suggested HPF and LPF can be enabled or adjusted in the Auralize editor.

For a first comparison, the suggested EQ is a useful starting point rather than a
"correct" or fully mastered setting. Listen for boom, muddiness, harshness, and
whether the room feels less exaggerated.

### 3. Compare dry, room, and EQ sound

Open `/ir/auralize`.

1. Choose an impulse response.
2. Choose **Click train**, **Drum groove**, or upload your own dry WAV source.
3. Play **Dry**, **In Room**, and **In Room + EQ** separately.
4. Use Loop if you want to compare the same phrase repeatedly.
5. Adjust the parametric EQ bands in the graph or in the controls below it.
6. Drag HPF/LPF markers horizontally in the graph, or use the switches and sliders.

The **Live Frequency Spectrum** panel shows:

- the unfiltered measured spectrum,
- the filtered measured spectrum, and
- the active EQ transfer response.

Only the **In Room + EQ** player applies the EQ live. The Dry and In Room players
remain unfiltered comparison references.

### Live microphone mode

Use **Live input** to feed microphone audio through the room and active EQ.

1. Press **Start mic** and allow microphone access.
2. Speak or play an instrument into the microphone.
3. Adjust the EQ while listening.
4. Press **Stop** to end live monitoring.

For privacy and browser compatibility, use Chrome or another modern browser and
serve the app over HTTPS when using it outside localhost.

## Screenshots

Screenshots will be stored in `docs/screenshots` and embedded below.

- `docs/screenshots/room-overview.png` — IR selection, playback, and decay metrics
- `docs/screenshots/frequency-analysis.png` — octave bands, EQ suggestions, and spectrogram
- `docs/screenshots/auralize-eq.png` — source selection, EQ graph, filters, and live spectrum
- `docs/screenshots/live-mic.png` — live microphone auralization controls

<!--
<img src="docs/screenshots/room-overview.png" alt="Room overview page" width="900">
<img src="docs/screenshots/frequency-analysis.png" alt="Frequency analysis page" width="900">
<img src="docs/screenshots/auralize-eq.png" alt="Auralize EQ page" width="900">
<img src="docs/screenshots/live-mic.png" alt="Live microphone page" width="900">
-->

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
