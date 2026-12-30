// Keeps an <audio> element in sync with its server-rendered `src`.
//
// Changing an <audio> element's `src` attribute does NOT make the browser pick
// up the new source once the element has already loaded — the media element
// only re-reads `src` after `.load()` is called. Because the EQ player's `src`
// changes every time the EQ/HPF/LPF changes, we reload it here so the next play
// uses the latest render. If it was already playing, we resume from the same
// position with the new sound.
const EqPlayer = {
  mounted() {
    this.lastSrc = this.el.currentSrc || this.el.src
  },

  updated() {
    const src = this.el.src
    if (src === this.lastSrc) return
    this.lastSrc = src

    const wasPlaying = !this.el.paused && !this.el.ended
    const resumeAt = this.el.currentTime

    // Debounce rapid changes (e.g. dragging a node) into a single reload.
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.el.load()
      if (wasPlaying) {
        const resume = () => {
          if (resumeAt > 0 && resumeAt < this.el.duration) {
            this.el.currentTime = resumeAt
          }
          this.el.play().catch(() => {})
          this.el.removeEventListener("loadedmetadata", resume)
        }
        this.el.addEventListener("loadedmetadata", resume)
      }
    }, 150)
  },

  destroyed() {
    clearTimeout(this.timer)
  },
}

export default EqPlayer
