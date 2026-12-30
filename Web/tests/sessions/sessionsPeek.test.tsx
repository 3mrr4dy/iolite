// @vitest-environment jsdom
/** The collapsed Sessions sidebar's list over the chat (src/features/sessionWorkspace/useSessionsPeek.ts), on the demo gateway. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { BrowserRouter, useLocation } from 'react-router'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { makeDemoGateway } from '@/demo'
import { parseRoute } from '@/features/shell/routes'
import { type ShellUI, ShellProvider } from '@/features/shell/ShellContext'
import type { UpdateWatch } from '@/features/shell/updates'
import { ModeSwitch, Workspace } from '@/features/sessionWorkspace/Workspace'
import { closeDelay, guardTime, openDelay, settleDelay } from '@/features/sessionWorkspace/useSessionsPeek'
import { useSidebarSize } from '@/features/sidebar/useSidebarSize'
import type { AppModel } from '@/model/AppModel'
import { workspaceOf } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { AppProvider } from '@/model/react'

vi.hoisted(() => {
  window.matchMedia = ((query: string) => ({ matches: query === '(pointer: fine)', addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})
vi.mock('@/features/thread/ThreadPane', () => ({ ThreadPane: ({ contactId }: { contactId: string }) => <div data-thread={contactId} /> }))
vi.mock('@/features/sessionWorkspace/SessionFooter', () => ({ SessionFooter: () => null }))

let root: Root
let page: HTMLElement
let gateway: GatewayModel
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  vi.stubGlobal('fetch', () => Promise.reject(new Error('no network')))
  // Slides end at once.
  Element.prototype.animate = function () {
    const animation = { cancel() {}, onfinish: null as (() => void) | null }
    queueMicrotask(() => act(() => animation.onfinish?.()))
    return animation as unknown as Animation
  }
  window.history.replaceState(null, '', '/g/demo-work/sessions')
  gateway = makeDemoGateway({ id: 'demo-work', name: 'Work', address: 'https://hermes.example.com', signedIn: true }, Date.now(), new URLSearchParams())
  gateway.start()
  page = document.body.appendChild(document.createElement('div'))
})
afterEach(() => {
  act(() => root.unmount())
  gateway.stop()
  document.body.replaceChildren()
  localStorage.clear()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

async function show(phone = false) {
  const observable = { subscribe: () => () => undefined, snapshot: () => 0 }
  const app = { ...observable, gateways: [], active: gateway } as unknown as AppModel
  const watch = { ...observable, isStale: false, update: null } as unknown as UpdateWatch
  function At() {
    const size = useSidebarSize(0, true)
    const route = parseRoute(useLocation().pathname)
    return route.kind === 'workspace' ? <Workspace gateway={gateway} selected={route.session} phone={phone} watch={watch} size={size} /> : <ModeSwitch gateway={gateway} phone={phone} />
  }
  root = createRoot(page)
  await act(async () => root.render(
    <BrowserRouter><AppProvider app={app}><TooltipProvider><ShellProvider value={{ showDialog() {}, isPhone: phone } as unknown as ShellUI}><At /></ShellProvider></TooltipProvider></AppProvider></BrowserRouter>
  ))
}

const aside = () => page.querySelector<HTMLElement>('aside[aria-label="Sessions"]')!
const peek = () => page.querySelector<HTMLElement>('[data-peek="open"]')
const middle = () => page.querySelector<HTMLElement>('button[aria-label="Show sessions"]')!
const chat = () => page.querySelector<HTMLElement>('main')!
const rows = () => [...page.querySelectorAll<HTMLElement>('[data-session-row]')]
const wait = (time: number) => act(async () => void vi.advanceTimersByTime(time))
let x = 0
/** Somewhere new each time, as a hand does. */
const move = (target: Element) => act(async () => void target.dispatchEvent(new MouseEvent('pointermove', { bubbles: true, clientX: ++x, clientY: 300 })))
const rest = async (target: Element, time: number) => {
  await move(target)
  await move(target)
  await wait(time)
}
const press = (target: Element, key: string) => act(async () => void target.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true })))
/** `detail`: 0 is the keyboard's click. */
const click = (target: Element, detail = 1) => act(async () => void target.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, detail })))
const down = (target: Element, pointerType = 'mouse') => act(async () => {
  const event = new MouseEvent('pointerdown', { bubbles: true, cancelable: true })
  Object.defineProperty(event, 'pointerType', { value: pointerType })
  target.dispatchEvent(event)
})

async function collapsed() {
  localStorage.setItem('usualbot.sidebarWidth', '87')
  localStorage.setItem('usualbot.sidebarListWidth', '320')
  window.innerWidth = 1200
  await act(async () => {
    await workspaceOf(gateway).create()
    await workspaceOf(gateway).create()
  })
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  await show()
}
async function hovered() {
  await collapsed()
  await wait(settleDelay)
  await rest(middle(), openDelay)
  expect(peek()).not.toBeNull()
  await wait(guardTime)
}
const saved = () => [localStorage.getItem('usualbot.sidebarWidth'), localStorage.getItem('usualbot.sidebarListWidth')]

it('shows the list at its own width while the pointer rests on the rail, and nothing is saved', async () => {
  await hovered()
  expect(peek()!.style.width).toBe('320px')
  expect(rows()).toHaveLength(2)
  expect(aside().dataset.mode).toBe('rail')
  await move(rows()[0])
  await wait(closeDelay * 3)
  expect(peek()).not.toBeNull()
  // A corner cut outside the list doesn't close it.
  await move(chat())
  await wait(closeDelay - 50)
  await move(rows()[0])
  await wait(closeDelay * 2)
  expect(peek()).not.toBeNull()
  await rest(chat(), closeDelay)
  expect(peek()).toBeNull()
  expect(saved()).toEqual(['87', '320'])
})

it('stays shut for a pointer passing, one already there as the rail appears, a held button and the rail’s own buttons', async () => {
  await collapsed()
  await rest(middle(), settleDelay + openDelay)
  expect(peek()).toBeNull()
  await rest(middle(), openDelay - 50)
  await move(chat())
  await wait(openDelay * 2)
  expect(peek()).toBeNull()
  await rest(page.querySelector('button[aria-label="New session"]')!, openDelay * 2)
  await rest(page.querySelector('[role="separator"]')!, openDelay * 2)
  expect(peek()).toBeNull()
  document.documentElement.setAttribute('data-column-drag', '')
  await rest(middle(), openDelay * 2)
  document.documentElement.removeAttribute('data-column-drag')
  expect(peek()).toBeNull()
})

it('takes no press meant for the rail as the list comes up under it', async () => {
  await collapsed()
  await wait(settleDelay)
  await rest(middle(), openDelay)
  const before = window.location.pathname
  await click(rows()[0])
  expect(window.location.pathname).toBe(before)
  await wait(guardTime)
  await click(rows()[0])
  expect(window.location.pathname).not.toBe(before)
  expect(peek()).not.toBeNull()
})

it('stays for a menu of its own and for words being typed', async () => {
  await hovered()
  const menu = page.querySelector<HTMLElement>('[aria-label^="Actions for"]')!
  await act(async () => menu.focus())
  await press(menu, 'Enter')
  expect(menu.getAttribute('aria-expanded')).toBe('true')
  await rest(document.documentElement, closeDelay * 4)
  expect(peek()).not.toBeNull()
  await press(document.querySelector('[role="menu"]')!, 'Escape')
  expect([menu.getAttribute('aria-expanded'), peek() !== null]).toEqual(['false', true])
  // The menu gives the focus back a moment later.
  await wait(10)
  const search = page.querySelector<HTMLInputElement>('input[aria-label="Search sessions"]')!
  await down(search)
  await act(async () => search.focus())
  await rest(chat(), closeDelay * 4)
  expect(peek()).not.toBeNull()
  await down(chat())
  expect(peek()).toBeNull()
})

it('opens by key on the sessions, and Escape goes back to the rail', async () => {
  await collapsed()
  middle().focus()
  await click(middle(), 0)
  expect(rows()).toContain(document.activeElement)
  // The pointer lying elsewhere doesn't take it away.
  await rest(chat(), closeDelay * 3)
  expect(peek()).not.toBeNull()
  await press(document.activeElement!, 'Escape')
  expect([peek(), document.activeElement]).toEqual([null, middle()])
})

it('stays closed after Escape until the pointer has left the rail', async () => {
  await hovered()
  await press(document.body, 'Escape')
  expect(peek()).toBeNull()
  await rest(middle(), openDelay * 2)
  expect(peek()).toBeNull()
  await move(chat())
  await rest(middle(), openDelay)
  expect(peek()).not.toBeNull()
})

it('opens by touch, and goes once a session is chosen', async () => {
  await collapsed()
  await down(middle(), 'touch')
  await click(middle())
  expect(peek()).not.toBeNull()
  await click(rows()[0])
  expect(window.location.pathname).toContain('/sessions/')
  expect(peek()).toBeNull()
})

it('keeps the same list, with its search, when it is expanded for good', async () => {
  await hovered()
  const search = page.querySelector<HTMLInputElement>('input[aria-label="Search sessions"]')!
  await click(peek()!.querySelector('button[aria-label="Expand Sidebar"]')!)
  expect([aside().dataset.mode, peek(), saved()]).toEqual(['list', null, ['320', '320']])
  expect(page.querySelector('input[aria-label="Search sessions"]')).toBe(search)
  await rest(chat(), closeDelay * 3)
  expect(rows()).toHaveLength(2)
})
