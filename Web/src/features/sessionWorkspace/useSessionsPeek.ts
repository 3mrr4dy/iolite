/**
 * The collapsed Sessions sidebar's list, shown over the chat for a moment: rest the pointer on the
 * rail, or press its middle by key or touch. It changes neither the sidebar's width nor whether it's
 * collapsed; Expand Sidebar does that.
 */
import { type MouseEvent, type PointerEvent as ReactPointerEvent, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { drawsMotion } from '@/features/shell/drawsMotion'
import { isEditable, isModalOpen } from '@/features/shell/useShortcuts'
import './sessionsPeek.css'

/** The rail has just appeared, often under the pointer that asked for it: that isn't asking for the list. */
export const settleDelay = 400
/** Long enough that a pointer on its way across the rail opens nothing. */
export const openDelay = 200
/** Long enough to cut a corner outside the list. */
export const closeDelay = 280
const closingTime = 120
/** A press meant for the rail, as the list comes up under it, opens nothing in the list. */
export const guardTime = 250

type Phase = 'closed' | 'open' | 'closing'

export function useSessionsPeek(rail: boolean) {
  const [phase, setPhase] = useState<Phase>('closed')
  const trigger = useRef<HTMLButtonElement>(null)
  const panel = useRef<HTMLDivElement>(null)
  const live = useRef<ReturnType<typeof start> | null>(null)
  const pressedBy = useRef('')
  /** Where the focus goes once this is drawn. */
  const focusNext = useRef<'list' | 'trigger' | null>(null)

  useEffect(() => {
    if (!rail) return
    const peek = start({ trigger, panel, setPhase, focusNext })
    live.current = peek
    return () => {
      peek.stop()
      live.current = null
      setPhase('closed')
    }
  }, [rail])

  useLayoutEffect(() => {
    const next = focusNext.current
    focusNext.current = null
    if (next === 'trigger') trigger.current?.focus({ preventScroll: true })
    if (next !== 'list') return
    const list = panel.current
    const target = list?.querySelector<HTMLElement>('[data-session-row][aria-current="true"]') ?? list?.querySelector<HTMLElement>('[data-session-row]') ?? list?.querySelector<HTMLElement>('[data-new-session]')
    target?.focus({ preventScroll: true })
  }, [phase])

  return {
    phase: rail ? phase : 'closed',
    panel,
    /** For the rail's middle. */
    trigger: {
      ref: trigger,
      onPointerDown: (event: ReactPointerEvent) => { pressedBy.current = event.pointerType },
      onClick: (event: MouseEvent) => live.current?.open(event.detail === 0 ? 'key' : pressedBy.current === 'touch' ? 'touch' : 'pointer')
    },
    /** Something in the list was chosen: a finger has no way to leave it, so it goes. */
    chose: () => live.current?.chose()
  }
}

function start({ trigger, panel, setPhase, focusNext }: {
  trigger: { current: HTMLElement | null }
  panel: { current: HTMLElement | null }
  setPhase: (phase: Phase) => void
  focusNext: { current: 'list' | 'trigger' | null }
}) {
  let isOpen = false
  let ready = false
  let openedBy: 'pointer' | 'touch' | 'key' = 'pointer'
  /** The pointer is on the list. */
  let inside = false
  /** The keyboard was the last thing used in the list. */
  let keys = false
  /** Closed by Escape under the pointer: it has to leave the rail before it opens the list again. */
  let dismissed = false
  let at: { x: number; y: number } | null = null
  let guarding: ReturnType<typeof setTimeout> | undefined
  let waiting: ReturnType<typeof setTimeout> | undefined
  let closing: ReturnType<typeof setTimeout> | undefined
  const settling = setTimeout(() => { ready = true }, settleDelay)

  const contains = (part: { current: HTMLElement | null }, target: EventTarget | null) => target instanceof Node && !!part.current?.contains(target)
  const cancel = () => {
    clearTimeout(waiting)
    waiting = undefined
  }
  /** A menu or dialog opened from the list, drawn elsewhere in the page. */
  const hasPopup = () => isModalOpen() || !!panel.current?.querySelector('[aria-expanded="true"], [data-state="open"]')
  const inUse = () => {
    const focused = document.activeElement
    return hasPopup() || (contains(panel, focused) && (keys || isEditable(focused)))
  }

  const open = (by: typeof openedBy) => {
    cancel()
    clearTimeout(closing)
    if (isOpen) return
    isOpen = true
    openedBy = by
    inside = by === 'pointer'
    keys = by === 'key'
    if (keys) focusNext.current = 'list'
    clearTimeout(guarding)
    guarding = by === 'pointer' ? setTimeout(() => { guarding = undefined }, guardTime) : undefined
    setPhase('open')
  }
  const close = () => {
    cancel()
    if (!isOpen) return
    isOpen = false
    if (!drawsMotion()) return setPhase('closed')
    setPhase('closing')
    closing = setTimeout(() => setPhase('closed'), closingTime)
  }
  /** What holds the list open can end with no event here, so look again until it has. */
  const leave = (wasInUse = false) => {
    waiting = setTimeout(() => {
      const busy = inUse()
      if (busy || wasInUse) leave(busy)
      else close()
    }, closeDelay)
  }

  const onMove = (event: PointerEvent) => {
    if (event.pointerType === 'touch') return
    // The browser repeats the last move when the page changes under a pointer at rest.
    const moved = at !== null && (at.x !== event.clientX || at.y !== event.clientY)
    at = { x: event.clientX, y: event.clientY }
    if (isOpen) {
      inside = contains(panel, event.target)
      if (inside) cancel()
      // Opened by touch or key, it stays for them however the pointer lies.
      else if (moved && !waiting) leave()
      return
    }
    if (!contains(trigger, event.target)) {
      dismissed = false
      cancel()
      return
    }
    if (waiting || !ready || dismissed || !moved || event.buttons || document.documentElement.hasAttribute('data-column-drag')) return
    waiting = setTimeout(() => {
      waiting = undefined
      if (!isModalOpen()) open('pointer')
    }, openDelay)
  }
  /** The pointer left the window. */
  const onLeave = (event: PointerEvent) => {
    if (event.pointerType === 'touch') return
    inside = false
    dismissed = false
    if (!isOpen) cancel()
    else if (!waiting) leave()
  }
  const onDown = (event: PointerEvent) => {
    if (!isOpen) return cancel()
    if (contains(panel, event.target)) keys = false
    else if (!hasPopup()) close()
  }
  const onClick = (event: Event) => {
    if (!isOpen || !guarding || !contains(panel, event.target)) return
    event.preventDefault()
    event.stopPropagation()
  }
  const onKey = (event: KeyboardEvent) => {
    if (!isOpen) return
    if (event.key === 'Escape') {
      // A menu, a field or a dialog took it for itself.
      if (event.defaultPrevented || event.isComposing || hasPopup()) return
      event.preventDefault()
      dismissed = inside
      if (contains(panel, document.activeElement)) focusNext.current = 'trigger'
      close()
    } else if (contains(panel, event.target)) keys = true
  }
  const onFocusOut = (event: FocusEvent) => {
    if (!isOpen || inside || !contains(panel, event.target) || !event.relatedTarget || contains(panel, event.relatedTarget) || hasPopup()) return
    close()
  }

  const page = document.documentElement
  document.addEventListener('pointermove', onMove)
  document.addEventListener('pointerdown', onDown, true)
  document.addEventListener('click', onClick, true)
  document.addEventListener('keydown', onKey)
  document.addEventListener('focusout', onFocusOut)
  page.addEventListener('pointerleave', onLeave)
  return {
    open,
    chose: () => { if (openedBy === 'touch') close() },
    stop: () => {
      cancel()
      clearTimeout(closing)
      clearTimeout(settling)
      clearTimeout(guarding)
      document.removeEventListener('pointermove', onMove)
      document.removeEventListener('pointerdown', onDown, true)
      document.removeEventListener('click', onClick, true)
      document.removeEventListener('keydown', onKey)
      document.removeEventListener('focusout', onFocusOut)
      page.removeEventListener('pointerleave', onLeave)
    }
  }
}
