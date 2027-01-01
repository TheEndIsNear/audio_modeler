// Real-time microphone auralization with the Web Audio API.
//
// Graph: mic -> [EQ biquads] -> ConvolverNode (room IR) -> output gain -> speakers.
//
// The ConvolverNode performs real-time partitioned convolution with the room's
// impulse response, and the BiquadFilterNodes use the same RBJ cookbook math as
// the server-side EQ, so the live sound matches the rendered "In Room + EQ".
//
// The hook owns the audio graph; LiveView only feeds it two attributes:
//   data-ir  - URL of the mono IR WAV to load into the convolver
//   data-eq  - JSON { bands: [{center, gain_db, q}], hpf, lpf } of the active EQ
// When those change (e.g. the user tweaks the EQ), `updated()` re-applies them
// live without stopping the stream.
const FILTER_Q = 0.7071067811865476

const LiveAuralize = {
  mounted() {
    this.running = false
    this.ctx = null
    this.stream = null
    this.eqNodes = []

    this.startBtn = this.el.querySelector('[data-role="start"]')
    this.stopBtn = this.el.querySelector('[data-role="stop"]')
    this.statusEl = this.el.querySelector('[data-role="status"]')
    this.gainEl = this.el.querySelector('[data-role="gain"]')

    this.startBtn.addEventListener("click", () => this.start())
    this.stopBtn.addEventListener("click", () => this.stop())
    this.gainEl.addEventListener("input", () => {
      if (this.outGain) this.outGain.gain.value = +this.gainEl.value
    })
  },

  updated() {
    if (!this.running) return
    if (this.el.dataset.ir !== this.loadedIr) {
      this.reloadIr()
    } else {
      this.applyEq()
    }
  },

  destroyed() {
    this.cleanup()
  },

  async start() {
    if (this.running) return
    try {
      window.dispatchEvent(new CustomEvent("live_auralize:start"))
      this.setStatus("requesting microphone…")
      const Ctx = window.AudioContext || window.webkitAudioContext
      this.ctx = new Ctx()

      await this.loadIr()

      this.stream = await navigator.mediaDevices.getUserMedia({
        audio: {echoCancellation: false, noiseSuppression: false, autoGainControl: false},
      })

      this.src = this.ctx.createMediaStreamSource(this.stream)

      this.outGain = this.ctx.createGain()
      this.outGain.gain.value = +this.gainEl.value

      this.convolver = this.ctx.createConvolver()
      this.convolver.normalize = true
      this.convolver.buffer = this.irBuffer
      this.convolver.connect(this.outGain)
      this.outGain.connect(this.ctx.destination)

      this.connectEq()
      await this.ctx.resume()

      this.running = true
      this.startBtn.classList.add("hidden")
      this.stopBtn.classList.remove("hidden")
      this.setStatus("live — monitoring your mic")
    } catch (e) {
      this.setStatus("could not start: " + (e.message || e.name))
      this.cleanup()
    }
  },

  async loadIr() {
    this.setStatus("loading room…")
    const resp = await fetch(this.el.dataset.ir)
    const bytes = await resp.arrayBuffer()
    this.irBuffer = await this.ctx.decodeAudioData(bytes)
    this.loadedIr = this.el.dataset.ir
  },

  async reloadIr() {
    try {
      await this.loadIr()
      this.convolver.buffer = this.irBuffer
      this.applyEq()
      this.setStatus("live — monitoring your mic")
    } catch (_e) {
      this.setStatus("could not load room")
    }
  },

  makeEq() {
    let spec = {}
    try {
      spec = JSON.parse(this.el.dataset.eq || "{}")
    } catch (_e) {
      spec = {}
    }

    const nodes = []
    if (spec.hpf) nodes.push(this.filter("highpass", spec.hpf, FILTER_Q, 0))
    if (spec.lpf) nodes.push(this.filter("lowpass", spec.lpf, FILTER_Q, 0))
    for (const b of spec.bands || []) {
      nodes.push(this.filter("peaking", b.center, b.q, b.gain_db))
    }
    return nodes
  },

  filter(type, freq, q, gain) {
    const f = this.ctx.createBiquadFilter()
    f.type = type
    f.frequency.value = freq
    f.Q.value = q
    f.gain.value = gain
    return f
  },

  connectEq() {
    this.eqNodes = this.makeEq()
    let prev = this.src
    for (const n of this.eqNodes) {
      prev.connect(n)
      prev = n
    }
    prev.connect(this.convolver)
  },

  applyEq() {
    if (!this.src) return
    this.src.disconnect()
    for (const n of this.eqNodes) n.disconnect()
    this.connectEq()
  },

  stop() {
    this.cleanup()
    this.setStatus("stopped")
    this.startBtn.classList.remove("hidden")
    this.stopBtn.classList.add("hidden")
  },

  cleanup() {
    this.running = false
    if (this.stream) {
      this.stream.getTracks().forEach(t => t.stop())
      this.stream = null
    }
    if (this.ctx) {
      this.ctx.close()
      this.ctx = null
    }
    this.src = null
    this.eqNodes = []
  },

  setStatus(text) {
    if (this.statusEl) this.statusEl.textContent = text
  },
}

export default LiveAuralize
