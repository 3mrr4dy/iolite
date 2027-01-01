/**
 * A Bot's waiting bubble is as wide as what it says. When that changes, its edge glides to the new
 * width instead of jumping. Only the width moves: its height is part of what the conversation scrolls by.
 */
interface Glide {
  /** The width it has at rest (px), and that of the line it's in. */
  width: number
  room: number
  animation: Animation | null
}

const glides = new WeakMap<HTMLElement, Glide>()
const glideTime = 260

/** Call after what's in the bubble changed, before it's painted. `inside`: anything in the bubble. */
export function glideCapsule(inside: HTMLElement | null, reduced: boolean): void {
  const capsule = inside?.closest<HTMLElement>('.reply-capsule')
  if (!capsule || typeof capsule.animate !== 'function') return
  const last = glides.get(capsule)
  const from = last?.animation ? capsule.offsetWidth : last?.width
  // Its own width shows only without the animation's.
  last?.animation?.cancel()
  capsule.removeAttribute('data-gliding')
  const width = capsule.offsetWidth
  const room = capsule.parentElement?.clientWidth ?? 0
  const next: Glide = { width, room, animation: null }
  glides.set(capsule, next)
  // A hidden WebView can freeze a width animation before the new timer fits.
  if (capsule.ownerDocument.hidden || reduced || from === undefined || last?.room !== room || Math.abs(width - from) < 2) return
  capsule.setAttribute('data-gliding', '')
  const animation = capsule.animate([{ width: `${from}px` }, { width: `${width}px` }], { duration: glideTime, easing: 'cubic-bezier(0.22, 1, 0.36, 1)' })
  next.animation = animation
  animation.onfinish = () => {
    if (next.animation !== animation) return
    next.animation = null
    capsule.removeAttribute('data-gliding')
  }
}
