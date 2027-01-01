// Drag/scroll interaction for the auralizer EQ graph.
//
// The SVG itself is re-rendered by the server on every change, so this hook
// never owns the DOM: it listens on the (persistent) container and on `window`
// during a drag, then pushes `drag_band` / `set_q` events. Pointer positions
// are mapped into SVG user space with `getScreenCTM()`, so the math matches the
// server's coordinate system regardless of how the SVG is scaled.
const FMIN = Math.log10(20)
const FMAX = Math.log10(20000)

const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v))

const EqGraph = {
  mounted() {
    this.geo = {
      w: +this.el.dataset.w,
      h: +this.el.dataset.h,
      padl: +this.el.dataset.padl,
      padb: +this.el.dataset.padb,
      range: +this.el.dataset.range,
    }
    this.active = null
    this.pending = null
    this.frame = null

    this.onDown = this.onDown.bind(this)
    this.onMove = this.onMove.bind(this)
    this.onUp = this.onUp.bind(this)
    this.onWheel = this.onWheel.bind(this)

    this.el.addEventListener("pointerdown", this.onDown)
    this.el.addEventListener("wheel", this.onWheel, {passive: false})
  },

  destroyed() {
    window.removeEventListener("pointermove", this.onMove)
    window.removeEventListener("pointerup", this.onUp)
    if (this.frame) cancelAnimationFrame(this.frame)
  },

  // Map client coordinates into SVG user space.
  clientToSvg(clientX, clientY) {
    const svg = this.el.querySelector("svg")
    const pt = svg.createSVGPoint()
    pt.x = clientX
    pt.y = clientY
    return pt.matrixTransform(svg.getScreenCTM().inverse())
  },

  // Map a point in SVG user space into {freq, gain}.
  svgToValues(x, y) {
    const {w, h, padl, padb, range} = this.geo
    const plotW = w - padl
    const plotH = h - padb
    const mid = plotH / 2

    const lf = FMIN + ((x - padl) / plotW) * (FMAX - FMIN)
    const freq = clamp(Math.pow(10, lf), 20, 20000)
    const gain = clamp(((mid - y) / (mid - 12)) * range, -12, 12)
    return {freq, gain}
  },

  onDown(e) {
    const cutoff = e.target.closest(".cutoff-node")
    if (cutoff) {
      e.preventDefault()
      this.cutoff = cutoff.dataset.kind
      this.active = null
      window.addEventListener("pointermove", this.onMove)
      window.addEventListener("pointerup", this.onUp)
      return
    }

    const node = e.target.closest(".eq-node")
    if (!node) return
    e.preventDefault()
    this.active = node.dataset.id
    node.style.cursor = "grabbing"
    this.activeNode = node

    // Offset between the node's current center and the grab point, so the node
    // stays fixed under the cursor instead of snapping to the click position.
    const dot = node.querySelector("circle")
    const grab = this.clientToSvg(e.clientX, e.clientY)
    this.offset = {
      x: +dot.getAttribute("cx") - grab.x,
      y: +dot.getAttribute("cy") - grab.y,
    }

    window.addEventListener("pointermove", this.onMove)
    window.addEventListener("pointerup", this.onUp)
  },

  onMove(e) {
    if (this.cutoff) {
      this.pushCutoff(e)
    } else if (this.active !== null) {
      this.push(e)
    }
  },

  onUp() {
    this.active = null
    this.cutoff = null
    this.offset = null
    if (this.activeNode) this.activeNode.style.cursor = "grab"
    this.activeNode = null
    window.removeEventListener("pointermove", this.onMove)
    window.removeEventListener("pointerup", this.onUp)
  },

  pushCutoff(e) {
    const svg = this.clientToSvg(e.clientX, e.clientY)
    const values = this.svgToValues(svg.x, svg.y)
    const kind = this.cutoff
    const lo = kind === "hpf" ? 20 : 500
    const hi = kind === "hpf" ? 2000 : 20000
    const value = clamp(values.freq, lo, hi)

    if (this.frame) return
    this.frame = requestAnimationFrame(() => {
      this.frame = null
      this.pending = null
      this.pushEvent(kind === "hpf" ? "drag_hpf" : "drag_lpf", {
        value: Math.round(value),
      })
    })
  },

  // Throttle to one push per animation frame so fast drags don't flood.
  push(e) {
    const svg = this.clientToSvg(e.clientX, e.clientY)
    const off = this.offset || {x: 0, y: 0}
    this.pending = {id: this.active, ...this.svgToValues(svg.x + off.x, svg.y + off.y)}
    if (this.frame) return
    this.frame = requestAnimationFrame(() => {
      this.frame = null
      const p = this.pending
      if (!p) return
      this.pushEvent("drag_band", {
        id: p.id,
        center: Math.round(p.freq),
        gain: +p.gain.toFixed(2),
      })
    })
  },

  onWheel(e) {
    const node = e.target.closest(".eq-node")
    if (!node) return
    e.preventDefault()
    const factor = e.deltaY < 0 ? 1.1 : 1 / 1.1
    const q = clamp(+node.dataset.q * factor, 0.3, 8)
    this.pushEvent("set_q", {id: node.dataset.id, value: q.toFixed(2)})
  },
}

export default EqGraph
