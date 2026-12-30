import { useCallback, useState } from 'react'
import { flushSync } from 'react-dom'
import { desktop } from '@/desktop'
import './macHeader.css'

/** The least and the usual size of a button here, in CSS pixels. */
const least = 24
const usual = 30
const rowOf = (actions: number, button: number) => (actions + 2) * button + 8 + (actions - 1) * 2 // With Bots and Sessions

/** The native controls stay the same size in screen points at every page zoom.
 * Measure what is left in CSS pixels, including after a zoom or fullscreen change.
 * The round controls shrink together. Show the whole label when there's room. */
export function headerFit(available: number, actions: number, labelledWidth = 120) {
  // The first actions leave one at a time, and the rest stay where they are at their least size.
  let folded = 0
  while (actions - folded > 2 && available < rowOf(actions - folded, least)) folded++
  const button = folded ? least : Math.max(least, Math.min(usual, (available - rowOf(actions, 0)) / (actions + 2)))
  return {
    folded,
    button,
    label: available >= rowOf(actions, usual) - usual + labelledWidth
  }
}

/** The header's ref, and how many of its first actions have no room now. */
export function useMacHeader(actions: number): [(row: HTMLElement | null) => (() => void) | undefined, number] {
  const [folded, setFolded] = useState(0)
  const ref = useCallback((row: HTMLElement | null) => {
    if (!desktop || !row || !actions) return
    let previous: number | undefined
    const title = row.querySelector<HTMLElement>('[data-new-session] span')
    const measure = () => {
      const padding = getComputedStyle(row)
      const available = row.getBoundingClientRect().width - parseFloat(padding.paddingLeft) - parseFloat(padding.paddingRight)
      // The icon, gap, inline padding and four pixels of clearance. Measure
      // the words even when clipped out of the row, including after font load.
      const fit = headerFit(available, actions, title ? Math.ceil(title.getBoundingClientRect().width) + 49 : undefined)
      row.style.setProperty('--mac-button', fit.button + 'px')
      row.toggleAttribute('data-session-label', fit.label)
      if (previous === fit.folded) return
      if (previous === undefined) setFolded(fit.folded)
      else flushSync(() => setFolded(fit.folded))
      previous = fit.folded
    }
    const observer = new ResizeObserver(measure)
    observer.observe(row)
    if (title) observer.observe(title)
    measure()
    return () => observer.disconnect()
  }, [actions])
  return [ref, actions ? folded : 0]
}
