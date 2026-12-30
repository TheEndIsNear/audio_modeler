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
// audio keeps playing: dragging a node, toggling a band, or moving the HPF/LPF
// re-tunes the filters without reloading or restarting playback. Native controls
// (play/pause/seek, and the loop attribute) keep working because we keep the
// <audio> element.
//
// LiveView feeds the active EQ as JSON on `data-eq`:
//   { bands: [{center, gain_db, q}], hpf, lpf }
const FILTER_Q = 0.7071067811865476

const EqPlayer = {
  mounted() {
    this.eqNodes = []
    this.started = false
    // Create the audio graph on first play so the AudioContext starts from a
    // user gesture (autoplay policy), then keep it for the element's lifetime.
    this.onPlay = () => this.ensureGraph()
    this.el.addEventListener("play", this.onPlay)
  },

  updated() {
    if (!this.started) return
    if (this.el.dataset.eq === this.lastEq) return
    this.applyEq()
  },

  destroyed() {
    this.el.removeEventListener("play", this.onPlay)
    if (this.ctx) this.ctx.close()
    this.ctx = null
  },

  ensureGraph() {
    if (this.started) {
      if (this.ctx.state === "suspended") this.ctx.resume()
      return
    }

    const Ctx = window.AudioContext || window.webkitAudioContext
    this.ctx = new Ctx()
    this.source = this.ctx.createMediaElementSource(this.el)
    this.out = this.ctx.createGain()
    this.out.connect(this.ctx.destination)
    this.connectEq()
    this.ctx.resume()
    this.started = true
  },

  spec() {
    try {
      return JSON.parse(this.el.dataset.eq || "{}")
    } catch (_e) {
      return {}
    }
  },

  makeEq() {
    const spec = this.spec()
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
    this.lastEq = this.el.dataset.eq
    this.eqNodes = this.makeEq()
    let prev = this.source
    for (const n of this.eqNodes) {
      prev.connect(n)
      prev = n
    }
    prev.connect(this.out)
  },

  // Rebuild the filter chain in place — playback continues uninterrupted.
  applyEq() {
    this.source.disconnect()
    for (const n of this.eqNodes) n.disconnect()
    this.connectEq()
  },
}

export default EqPlayer
