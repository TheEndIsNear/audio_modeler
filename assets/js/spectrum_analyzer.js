// Live frequency-spectrum display for the EQ player.
const SpectrumAnalyzer = {
  mounted() {
    this.canvas = this.el.querySelector("canvas")
    this.player = document.querySelector('[id^="player-eq-"]')
    this.frame = null
    this.onStart = (event) => this.start(event.detail.beforeAnalyser, event.detail.analyser)
    this.onStop = () => this.stop()
    this.onUpdate = () => this.draw()
    window.addEventListener("eq-spectrum:start", this.onStart)
    window.addEventListener("eq-spectrum:stop", this.onStop)
    window.addEventListener("eq-spectrum:update", this.onUpdate)
    this.resizeObserver = new ResizeObserver(() => this.draw())
    this.resizeObserver.observe(this.canvas)
  },

  updated() {
    this.player = document.querySelector('[id^="player-eq-"]')
    this.draw()
    if (this.player && !this.player.paused) this.drawLive()
  },

  destroyed() {
    if (this.frame) cancelAnimationFrame(this.frame)
    window.removeEventListener("eq-spectrum:start", this.onStart)
    window.removeEventListener("eq-spectrum:stop", this.onStop)
    window.removeEventListener("eq-spectrum:update", this.onUpdate)
    this.resizeObserver?.disconnect()
  },

  start(beforeAnalyser, analyser) {
    this.beforeAnalyser = beforeAnalyser
    this.analyser = analyser
    if (this.frame) cancelAnimationFrame(this.frame)
    this.frame = null
    this.drawLive()
  },

  stop() {
    if (this.frame) cancelAnimationFrame(this.frame)
    this.frame = null
  },

  drawLive() {
    if (this.frame) return
    const render = () => {
      this.draw()
      if (this.player && !this.player.paused) this.frame = requestAnimationFrame(render)
      else this.frame = null
    }
    this.frame = requestAnimationFrame(render)
  },

  spec() {
    try {
      return JSON.parse(this.player?.dataset.eq || "{}")
    } catch (_e) {
      return {}
    }
  },

  draw() {
    if (!this.canvas) return
    const rect = this.canvas.getBoundingClientRect()
    const width = Math.max(300, rect.width)
    const height = Math.max(220, rect.height)
    const dpr = window.devicePixelRatio || 1
    if (this.canvas.width !== Math.round(width * dpr) || this.canvas.height !== Math.round(height * dpr)) {
      this.canvas.width = Math.round(width * dpr)
      this.canvas.height = Math.round(height * dpr)
    }

    const context = this.canvas.getContext("2d")
    context.setTransform(dpr, 0, 0, dpr, 0, 0)
    context.clearRect(0, 0, width, height)

    const pad = {left: 46, right: 12, top: 22, bottom: 30}
    const plotW = width - pad.left - pad.right
    const plotH = height - pad.top - pad.bottom

    context.font = "10px ui-sans-serif, system-ui, sans-serif"
    context.textBaseline = "middle"

    for (const db of [12, 6, 0, -6, -12, -24, -48, -72]) {
      const y = pad.top + (12 - db) / 84 * plotH
      context.beginPath()
      context.moveTo(pad.left, y)
      context.lineTo(width - pad.right, y)
      context.strokeStyle = db === 0 ? "rgba(148,163,184,.28)" : "rgba(148,163,184,.12)"
      context.setLineDash(db === 0 ? [5, 4] : [])
      context.stroke()
      context.textAlign = "right"
      context.fillStyle = "rgba(148,163,184,.75)"
      context.fillText(`${db > 0 ? "+" : ""}${db}`, pad.left - 7, y)
    }

    context.setLineDash([])
    for (const hz of [20, 31, 50, 80, 125, 200, 315, 500, 800, 1250, 2000, 3150, 5000, 8000, 12500, 20000]) {
      const x = this.xFor(hz, pad, plotW)
      context.beginPath()
      context.moveTo(x, pad.top)
      context.lineTo(x, pad.top + plotH)
      context.strokeStyle = "rgba(148,163,184,.10)"
      context.stroke()
      context.textAlign = hz === 20 ? "left" : hz === 20000 ? "right" : "center"
      context.fillStyle = "rgba(148,163,184,.75)"
      context.fillText(hz >= 1000 ? `${hz / 1000}k` : `${hz}`, x, height - 14)
    }

    this.drawLegend(context, width, pad)
    this.drawFilterCurve(context, pad, plotW, plotH)
    this.drawMeasuredSpectrum(context, pad, plotW, plotH)
  },

  xFor(hz, pad, plotW) {
    return pad.left + (Math.log10(hz) - Math.log10(20)) / (Math.log10(20000) - Math.log10(20)) * plotW
  },

  yFor(db, pad, plotH) {
    return pad.top + (12 - db) / 84 * plotH
  },

  drawLegend(context, width, pad) {
    context.textAlign = "left"
    context.lineWidth = 2
    context.beginPath()
    context.moveTo(pad.left, 9)
    context.lineTo(pad.left + 18, 9)
    context.strokeStyle = "#38bdf8"
    context.stroke()
    context.fillStyle = "rgba(148,163,184,.9)"
    context.fillText("Unfiltered", pad.left + 24, 9)

    context.beginPath()
    context.moveTo(pad.left + 108, 9)
    context.lineTo(pad.left + 126, 9)
    context.strokeStyle = "#f97316"
    context.stroke()
    context.fillStyle = "rgba(148,163,184,.9)"
    context.fillText("Filtered", pad.left + 132, 9)

    context.beginPath()
    context.moveTo(pad.left + 196, 9)
    context.lineTo(pad.left + 214, 9)
    context.strokeStyle = "#4ade80"
    context.stroke()
    context.fillStyle = "rgba(148,163,184,.9)"
    context.fillText("EQ response", pad.left + 220, 9)
  },

  drawMeasuredSpectrum(context, pad, plotW, plotH) {
    if (this.beforeAnalyser) {
      this.drawAnalyser(context, this.beforeAnalyser, pad, plotW, plotH, "#38bdf8", 1.8)
    }
    if (this.analyser) {
      this.drawAnalyser(context, this.analyser, pad, plotW, plotH, "#f97316", 1.8)
    }
  },

  drawAnalyser(context, analyser, pad, plotW, plotH, color, lineWidth) {
    const bins = new Uint8Array(analyser.frequencyBinCount)
    analyser.getByteFrequencyData(bins)
    const sampleRate = analyser.context?.sampleRate || 48000

    context.beginPath()
    let started = false
    for (let i = 0; i < bins.length; i++) {
      const hz = i * sampleRate / analyser.fftSize
      if (hz < 20 || hz > 20000) continue
      const x = this.xFor(hz, pad, plotW)
      const db = bins[i] / 255 * 84 - 72
      const y = this.yFor(db, pad, plotH)
      if (!started) context.moveTo(x, y)
      else context.lineTo(x, y)
      started = true
    }
    context.strokeStyle = color
    context.lineWidth = lineWidth
    context.stroke()
  },

  drawFilterCurve(context, pad, plotW, plotH) {
    const spec = this.spec()
    context.beginPath()
    for (let i = 0; i <= 240; i++) {
      const hz = 20 * Math.pow(1000, i / 240)
      const gain = this.transferGain(hz, spec)
      const x = this.xFor(hz, pad, plotW)
      const y = this.yFor(gain, pad, plotH)
      if (i === 0) context.moveTo(x, y)
      else context.lineTo(x, y)
    }
    context.strokeStyle = "#4ade80"
    context.lineWidth = 2
    context.stroke()
  },

  transferGain(hz, spec) {
    let gainDb = 0
    if (spec.hpf) gainDb += this.cutoffGain(hz, spec.hpf, "high")
    if (spec.lpf) gainDb += this.cutoffGain(hz, spec.lpf, "low")

    for (const band of spec.bands || []) {
      gainDb += this.peakingGain(hz, band)
    }
    return Math.max(-72, Math.min(12, gainDb))
  },

  peakingGain(hz, band) {
    const gain = band.gain_db || 0
    const center = band.center
    const q = Math.max(band.q || 1, 0.3)
    const sampleRate = this.player?.sampleRate || 48000
    const a = Math.pow(10, gain / 40)
    const omega = 2 * Math.PI * hz / sampleRate
    const omega0 = 2 * Math.PI * center / sampleRate
    const cos0 = Math.cos(omega0)
    const sin0 = Math.sin(omega0)
    const alpha = sin0 / (2 * q)

    const b0 = 1 + alpha * a
    const b1 = -2 * cos0
    const b2 = 1 - alpha * a
    const a0 = 1 + alpha / a
    const a1 = -2 * cos0
    const a2 = 1 - alpha / a

    const cos1 = Math.cos(omega)
    const cos2 = Math.cos(2 * omega)
    const sin1 = Math.sin(omega)
    const sin2 = Math.sin(2 * omega)

    const numRe = b0 + b1 * cos1 + b2 * cos2
    const numIm = -(b1 * sin1 + b2 * sin2)
    const denRe = a0 + a1 * cos1 + a2 * cos2
    const denIm = -(a1 * sin1 + a2 * sin2)

    const num2 = numRe * numRe + numIm * numIm
    const den2 = denRe * denRe + denIm * denIm
    return 10 * Math.log10(Math.max(num2 / den2, 1e-12))
  },

  cutoffGain(hz, cutoff, kind) {
    const ratio = hz / cutoff
    const q = 0.7071067811865476

    if (kind === "high") {
      const r2 = ratio * ratio
      const num = r2
      const den = r2 * r2 + (1 / (q * q) - 2) * r2 + 1
      return 10 * Math.log10(Math.max(num / den, 1e-12))
    }

    const r2 = ratio * ratio
    const den = r2 * r2 + (1 / (q * q) - 2) * r2 + 1
    return 10 * Math.log10(Math.max(1 / den, 1e-12))
  },
}

export default SpectrumAnalyzer
