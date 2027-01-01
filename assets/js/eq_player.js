// Live EQ for the "In Room + EQ" player.
//
// The <audio> element plays the dry-in-room ("wet") render — the source already
// convolved with the room IR, with NO EQ baked in. We route it through the Web
// Audio API and apply the EQ with BiquadFilterNodes:
//
//   <audio> -> MediaElementSource -> [hpf?] -> [lpf?] -> [peaking bands...] -> out
//
// Because the room convolution and the EQ are both linear (LTI) filters, applying
// the EQ here to the already-in-room signal is identical to the server applying it
// to the source before the room. The upside is the EQ updates *live* while the
// audio keeps playing. Native controls (play/pause/seek, and the loop attribute)
// keep working because we keep the <audio> element.
//
// Dragging a node changes a filter's frequency/gain/Q but NOT the shape of the
// chain, so we ramp the existing nodes' AudioParams smoothly in place — never
// disconnecting a live node, which would click/crackle. We only rebuild the chain
// when the shape changes (a band or the HPF/LPF is added or removed).
//
// LiveView feeds the active EQ as JSON on `data-eq`:
//   { bands: [{center, gain_db, q}], hpf, lpf }
const FILTER_Q = 0.7071067811865476
const RAMP = 0.02 // seconds — short glide that avoids zipper noise

const EqPlayer = {
  mounted() {
    this.eqNodes = []
    this.started = false
    this.spectrumFrame = null
    this.onPlay = () => this.ensureGraph()
    this.onPause = () => this.stopSpectrum()
    this.el.addEventListener("play", this.onPlay)
    this.el.addEventListener("pause", this.onPause)
  },

  updated() {
    if (!this.started) return
    if (this.el.dataset.eq === this.lastEq) return
    this.applyEq()
  },

  destroyed() {
    this.el.removeEventListener("play", this.onPlay)
    this.el.removeEventListener("pause", this.onPause)
    if (this.spectrumFrame) cancelAnimationFrame(this.spectrumFrame)
    if (this.ctx) this.ctx.close()
    this.ctx = null
  },

  stopSpectrum() {
    if (this.spectrumFrame) cancelAnimationFrame(this.spectrumFrame)
    this.spectrumFrame = null
    this.dispatchSpectrumStop()
  },

  dispatchSpectrumStart() {
    window.dispatchEvent(new CustomEvent("eq-spectrum:start", {
      detail: {beforeAnalyser: this.beforeAnalyser, analyser: this.analyser},
    }))
  },

  dispatchSpectrumStop() {
    window.dispatchEvent(new CustomEvent("eq-spectrum:stop"))
  },

  ensureGraph() {
    if (this.started) {
      if (this.ctx.state === "suspended") this.ctx.resume()
      return
    }

    const Ctx = window.AudioContext || window.webkitAudioContext
    this.ctx = new Ctx()
    this.source = this.ctx.createMediaElementSource(this.el)
    this.analyser = this.ctx.createAnalyser()
    this.analyser.fftSize = 2048
    this.analyser.smoothingTimeConstant = 0.82
    this.beforeAnalyser = this.ctx.createAnalyser()
    this.beforeAnalyser.fftSize = 2048
    this.beforeAnalyser.smoothingTimeConstant = 0.82
    this.out = this.ctx.createGain()
    this.out.connect(this.ctx.destination)
    this.rebuild(this.specEntries())
    this.ctx.resume()
    this.started = true
    this.dispatchSpectrumStart()
  },

  spec() {
    try {
      return JSON.parse(this.el.dataset.eq || "{}")
    } catch (_e) {
      return {}
    }
  },

  // Flatten the spec into an ordered list of {type, freq, q, gain} entries so we
  // can compare "shape" and update nodes positionally.
  specEntries() {
    const spec = this.spec()
    const entries = []
    if (spec.hpf) entries.push({type: "highpass", freq: spec.hpf, q: FILTER_Q, gain: 0})
    if (spec.lpf) entries.push({type: "lowpass", freq: spec.lpf, q: FILTER_Q, gain: 0})
    for (const b of spec.bands || []) {
      entries.push({type: "peaking", freq: b.center, q: b.q, gain: b.gain_db})
    }
    return entries
  },

  sameShape(entries) {
    return (
      this.eqNodes.length === entries.length &&
      this.eqNodes.every((n, i) => n.type === entries[i].type)
    )
  },

  applyEq() {
    this.lastEq = this.el.dataset.eq
    window.dispatchEvent(new CustomEvent("eq-spectrum:update", {
      detail: {eq: this.el.dataset.eq},
    }))
    const entries = this.specEntries()
    if (this.sameShape(entries)) {
      entries.forEach((e, i) => this.tune(this.eqNodes[i], e))
    } else {
      this.rebuild(entries)
    }
  },

  // Smoothly glide a filter's parameters to their new values (no reconnecting).
  tune(node, {freq, q, gain}) {
    const t = this.ctx.currentTime
    node.frequency.setTargetAtTime(freq, t, RAMP)
    node.Q.setTargetAtTime(q, t, RAMP)
    node.gain.setTargetAtTime(gain, t, RAMP)
  },

  rebuild(entries) {
    this.lastEq = this.el.dataset.eq
    this.source.disconnect()
    for (const n of this.eqNodes) n.disconnect()
    this.analyser.disconnect()
    this.beforeAnalyser.disconnect()

    // Recreate only the EQ chain. The source remains the same MediaElementSource.
    this.eqNodes = entries.map(e => {
      const f = this.ctx.createBiquadFilter()
      f.type = e.type
      f.frequency.value = e.freq
      f.Q.value = e.q
      f.gain.value = e.gain
      return f
    })

    this.source.connect(this.beforeAnalyser)

    let prev = this.source
    for (const n of this.eqNodes) {
      prev.connect(n)
      prev = n
    }

    // The filtered analyser sits after the EQ chain. When the chain shape
    // changes, rebuilding must keep the live spectrum hooked to the analysers.
    prev.connect(this.analyser)
    this.analyser.connect(this.out)
    this.dispatchSpectrumStart()
  },
}

export default EqPlayer
