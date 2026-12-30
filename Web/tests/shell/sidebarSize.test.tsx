// @vitest-environment jsdom
/** The sidebar's saved width through Collapse and Expand (src/features/sidebar/useSidebarSize.ts). */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { SidebarColumn } from '@/features/sidebar/SidebarColumn'
import { ResizeEdge } from '@/features/sidebar/ResizeEdge'
import { useSidebarSize } from '@/features/sidebar/useSidebarSize'
import { storeWidth, storedWidth } from '@/features/sidebar/sidebarWidth'

let root: Root
let size: ReturnType<typeof useSidebarSize>

/** The shell: one size, and the edge of whichever mode is on screen. */
function Probe({ sessions }: { sessions: boolean }) {
  size = useSidebarSize(0, sessions)
  return (
    <SidebarColumn width={size.width}>
      <ResizeEdge key={String(sessions)} size={size} label={sessions ? 'Sessions' : 'Bots'} onToggle={size.toggle} />
    </SidebarColumn>
  )
}

const page = document.createElement('div')
const show = (sessions: boolean) => act(() => root.render(<Probe sessions={sessions} />))
function open(sessions = false) {
  root = createRoot(page)
  show(sessions)
}
const edge = () => page.querySelector<HTMLElement>('[role="separator"]')!
const send = (event: Event) => act(() => void edge().dispatchEvent(event))
const pointer = (type: string, clientX: number) => send(new MouseEvent(type, { bubbles: true, button: 0, clientX }))
const oldSessions = (width: number, collapsed: boolean) => localStorage.setItem('usualbot.sessionSidebar', JSON.stringify({ width, collapsed }))

beforeEach(() => {
  document.body.appendChild(page)
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  // Keep the same store across mounts, even on Node builds with Web Storage disabled.
  const values = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => values.get(key) ?? null,
    setItem: (key: string, value: string) => values.set(key, value),
    removeItem: (key: string) => values.delete(key)
  })
  window.innerWidth = 1200
  HTMLElement.prototype.setPointerCapture = () => undefined
})

afterEach(() => {
  act(() => root.unmount())
  page.remove()
  vi.unstubAllGlobals()
})

it('keeps the saved width through a collapse and a reload', () => {
  storeWidth(340)
  open()
  expect(size.width).toBe(340)
  act(() => size.toggle())
  expect(size.width).toBe(87)
  act(() => root.unmount())

  open()
  expect(size.width).toBe(87)
  act(() => size.toggle())
  expect(size.width).toBe(340)
})

it('leaves the saved width alone when the window has no room to expand', () => {
  storeWidth(340)
  window.innerWidth = 500
  open()
  expect(size).toMatchObject({ width: 87, canLeaveRail: false })
  act(() => size.toggle())
  act(() => {
    window.innerWidth = 1200
    window.dispatchEvent(new Event('resize'))
  })
  expect(size.width).toBe(340)
})

it('is one size for Bots and Sessions: dragged, moved by key and collapsed in either, and after a relaunch', () => {
  open()
  pointer('pointerdown', 250)
  pointer('pointermove', 310)
  pointer('pointerup', 310)
  show(true)
  expect(edge().getAttribute('aria-valuenow')).toBe('310')
  send(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true }))
  show(false)
  expect(size.width).toBe(330)
  send(new MouseEvent('dblclick', { bubbles: true }))
  show(true)
  expect(size.isRail).toBe(true)
  act(() => root.unmount())

  open(true)
  expect(size.isRail).toBe(true)
  act(() => size.toggle())
  expect(size.width).toBe(330)
})

it('lets go of a drag when the mode changes under it', () => {
  open()
  pointer('pointerdown', 250)
  pointer('pointermove', 310)
  expect(edge().getAttribute('aria-valuenow')).toBe('310')
  show(true)
  expect(size.width).toBe(250)
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(false)
  expect(edge().getAttribute('aria-valuenow')).toBe('250')
})

it('drags no wider than the window has room for', () => {
  window.innerWidth = 720
  open(true)
  act(() => size.settle(380))
  expect(size).toMatchObject({ width: 360, most: 360, isRail: false })
})

it.each([
  { shown: 'Sessions', sessions: true, bots: 280, collapsed: false, width: 340, expanded: 340 },
  { shown: 'collapsed Sessions', sessions: true, bots: 280, collapsed: true, width: 87, expanded: 340 },
  { shown: 'Bots', sessions: false, bots: 280, collapsed: true, width: 280, expanded: 280 },
  { shown: 'Bots, never sized', sessions: false, bots: null, collapsed: false, width: 340, expanded: 340 }
])('keeps the size of the mode on screen from before they shared one: $shown', ({ sessions, bots, collapsed, width, expanded }) => {
  if (bots) storeWidth(bots)
  oldSessions(340, collapsed)
  open(sessions)
  expect(size.width).toBe(width)
  expect(storedWidth()).toBe(width)
  if (size.isRail) act(() => size.toggle())
  expect(size.width).toBe(expanded)
  act(() => root.unmount())
  // Done once: the other mode at the next launch doesn't bring its old size back.
  open(!sessions)
  expect(size.width).toBe(expanded)
})

it.each([false, true])('avoids WebKit text selection on drag and uses the release position in either mode (sessions %s)', (sessions) => {
  open(sessions)
  const press = new MouseEvent('pointerdown', { bubbles: true, cancelable: true, button: 0, clientX: 250 })
  send(press)
  expect(press.defaultPrevented).toBe(true)
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(true)
  for (const x of [310, 245, 220, 213, 185]) pointer('pointermove', x)
  expect(edge().getAttribute('aria-valuenow')).toBe('220')
  expect(edge().parentElement?.style.width).toBe('220px')
  expect(storedWidth()).toBe(250)
  pointer('pointermove', 262)
  pointer('pointerup', 272)
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(false)
  show(!sessions)
  expect(size.width).toBe(272)
  expect(storedWidth()).toBe(272)
})

it.each(['pointercancel', 'lostpointercapture', 'blur', 'Escape'])('releases on %s, leaving no cursor or accidental resize', (reason) => {
  storeWidth(287)
  open()
  pointer('pointerdown', 287)
  pointer('pointermove', 104)
  expect(size.isRail).toBe(true)
  if (reason === 'Escape') act(() => void window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })))
  else if (reason === 'blur') act(() => void window.dispatchEvent(new Event('blur')))
  else pointer(reason, 104)
  pointer('pointerup', 100)
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(false)
  expect(edge().hasAttribute('data-dragging')).toBe(false)
  expect(size.width).toBe(287)
  expect(storedWidth()).toBe(287)
})

it('ignores other pointers, secondary buttons and clicks, then allows a fresh drag after folding', () => {
  open()
  send(new MouseEvent('pointerdown', { button: 2, bubbles: true }))
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(false)
  pointer('pointerdown', 250)
  pointer('pointerup', 252)
  expect(size.width).toBe(250)
  pointer('pointerdown', 250)
  send(Object.assign(new MouseEvent('pointerup', { bubbles: true, clientX: 330 }), { pointerId: 4 }))
  expect(document.documentElement.hasAttribute('data-column-drag')).toBe(true)
  pointer('pointerup', 99)
  expect(size.isRail).toBe(true)
  pointer('pointerdown', 87)
  pointer('pointermove', 198)
  pointer('pointerup', 263)
  expect(size.width).toBe(263)
})

it('does not overwrite the preferred width if there is room for the rail only', () => {
  window.innerWidth = 500
  storeWidth(276)
  open()
  pointer('pointerdown', 87)
  pointer('pointermove', 312)
  expect(edge().getAttribute('aria-valuenow')).toBe('87')
  pointer('pointerup', 312)
  expect(storedWidth()).toBe(276)
})

it('uses the correct drag direction on a right-to-left sidebar', () => {
  open(true)
  edge().style.direction = 'rtl'
  pointer('pointerdown', 500)
  pointer('pointermove', 460)
  pointer('pointerup', 460)
  expect(size.width).toBe(290)
})

it('keeps the conversation render stable across incremental changes and preserves the keyboard controls', () => {
  open()
  pointer('pointerdown', 250)
  pointer('pointermove', 260)
  const first = size
  for (let x = 261; x <= 320; ++x) pointer('pointermove', x)
  expect(size).toBe(first)
  expect(edge().parentElement?.style.width).toBe('320px')
  pointer('pointerup', 321)
  expect(storedWidth()).toBe(321)
  send(new KeyboardEvent('keydown', { key: 'End', bubbles: true }))
  expect(size.width).toBe(380)
  send(new KeyboardEvent('keydown', { key: 'Home', bubbles: true }))
  expect(size.isRail).toBe(true)
  show(true)
  act(() => size.toggle())
  expect(size.width).toBe(380)
})
