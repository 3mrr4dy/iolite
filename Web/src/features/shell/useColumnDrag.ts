import { type PointerEvent, useLayoutEffect, useRef } from 'react'

type Drag = { id: number; x: number; width: number; direction: number; moved: boolean; release: () => void }

/** Keep one pointer in charge even outside the column's limits. Preview is
 * transient. Only a normal release writes the chosen width to preferences. */
export function useColumnDrag(
  width: number,
  preview: (value: number | null) => void,
  commit: (value: number) => void,
  constrain: (start: number, delta: number) => number,
  side: 'start' | 'right'
) {
  const active = useRef<Drag | null>(null)
  useLayoutEffect(() => () => active.current?.release(), [])

  function onPointerDown(event: PointerEvent<HTMLDivElement>) {
    if (event.button !== 0 || event.isPrimary === false || active.current) return
    const edge = event.currentTarget
    const root = edge.ownerDocument.documentElement
    if (root.hasAttribute('data-column-drag')) return
    // Capture routes events, but WebKit still starts native text selection
    // from the separator unless the initiating press is cancelled.
    event.preventDefault()
    const id = event.pointerId
    const direction = side === 'right' || getComputedStyle(edge).direction === 'rtl' ? -1 : 1
    edge.setPointerCapture(id)
    edge.setAttribute('data-dragging', '')
    root.setAttribute('data-column-drag', '')
    function release() {
      if (active.current?.release !== release) return
      active.current = null
      window.removeEventListener('blur', release)
      window.removeEventListener('keydown', escape, true)
      root.removeAttribute('data-column-drag')
      edge.removeAttribute('data-dragging')
      if (edge.hasPointerCapture?.(id)) edge.releasePointerCapture(id)
      preview(null)
    }
    function escape(key: KeyboardEvent) {
      if (key.key !== 'Escape') return
      key.preventDefault()
      key.stopPropagation()
      release()
    }
    active.current = { id, x: event.clientX, width, direction, moved: false, release }
    window.addEventListener('blur', release)
    window.addEventListener('keydown', escape, true)
  }

  function update(event: PointerEvent, final: boolean) {
    const drag = active.current
    if (!drag || drag.id !== event.pointerId) return
    const delta = (event.clientX - drag.x) * drag.direction
    // A click or double click should not change the saved width.
    drag.moved ||= Math.abs(delta) >= 3
    if (final) drag.release()
    if (drag.moved) (final ? commit : preview)(constrain(drag.width, delta))
  }
  function cancel(event: PointerEvent) {
    const drag = active.current
    if (drag && drag.id === event.pointerId) drag.release()
  }
  return {
    onPointerDown,
    onPointerMove: (event: PointerEvent) => update(event, false),
    onPointerUp: (event: PointerEvent) => update(event, true),
    onPointerCancel: cancel,
    onLostPointerCapture: cancel
  }
}
