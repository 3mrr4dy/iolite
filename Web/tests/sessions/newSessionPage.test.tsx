// @vitest-environment jsdom
/** New session as the page does it: buttons, keys, tabs, Back and a phone, on the demo gateway. The conversation itself is left out. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { BrowserRouter, useLocation } from 'react-router'
import { toast } from 'sonner'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { makeDemoGateway } from '@/demo'
import { parseRoute } from '@/features/shell/routes'
import { type ShellUI, ShellProvider } from '@/features/shell/ShellContext'
import type { UpdateWatch } from '@/features/shell/updates'
import { ModeSwitch, Workspace } from '@/features/sessionWorkspace/Workspace'
import { sessionTabsOf } from '@/features/sessionWorkspace/sessionTabs'
import { useSidebarSize } from '@/features/sidebar/useSidebarSize'
import type { AppModel } from '@/model/AppModel'
import { workspaceOf } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { AppProvider } from '@/model/react'
import { Microphone } from '@/model/voice/microphone'
import { voiceServices } from '@/model/voice/services'
import type { TranscriptionStream } from '@/model/voice/transcription'
import { VoiceNoteRecorder } from '@/model/voice/voiceNoteRecorder'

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
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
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
const button = (name: string) => page.querySelector<HTMLButtonElement>(`button[aria-label="${name}"]`)!
const click = (name: string) => act(async () => button(name).click())
const box = () => page.querySelector<HTMLTextAreaElement>('textarea[aria-label="First message"]')
const open = () => page.querySelector<HTMLElement>('[data-thread]')?.dataset.thread
const tabs = () => [...page.querySelectorAll('[data-session-tab]')].map((tab) => tab.textContent)
const type = (text: string) => act(async () => {
  Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(box(), text)
  box()!.dispatchEvent(new Event('input', { bubbles: true }))
})
const enter = () => act(async () => void box()!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })))
const back = () => act(async () => {
  const moved = new Promise((resolve) => window.addEventListener('popstate', resolve, { once: true }))
  window.history.back()
  await moved
})
const made = () => workspaceOf(gateway).rows.length
async function send(text: string) {
  await type(text)
  await enter()
}

it('opens one page however often it is asked for, ready to type, and makes nothing', async () => {
  await show()
  const before = window.history.length
  const kept = localStorage.length
  for (let press = 0; press < 5; press++) await click('New session')
  expect([made(), sessionTabsOf(gateway).ids, tabs(), open()]).toEqual([0, [], [], undefined])
  expect([window.history.length, localStorage.length]).toEqual([before, kept])
  expect(document.activeElement).toBe(box())
  expect(button('Send first message').getAttribute('aria-disabled')).toBe('true')
  await click('Send first message')
  await send('  \n ')
  expect([made(), window.location.pathname]).toEqual([0, '/g/demo-work/sessions'])
})

it('makes one session from two Enters, and New session after it keeps that tab and its own draft', async () => {
  await show()
  await click('New session')
  await type('خطة السفر')
  await act(async () => {
    for (let press = 0; press < 2; press++) box()!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }))
  })
  const [first] = workspaceOf(gateway).rows
  expect([made(), open()]).toEqual([1, 'session:' + first.id])
  for (let press = 0; press < 3; press++) await click('New session')
  expect([made(), sessionTabsOf(gateway).ids, tabs()]).toEqual([1, [first.id], [first.title, 'New tab']])
  await type('Half a thought')
  // To the session and back, by the tab, by Back and by the button.
  await act(async () => page.querySelector<HTMLElement>(`[data-session-tab="${first.id}"]`)!.click())
  expect(open()).toBe('session:' + first.id)
  await back()
  expect([box()?.value, tabs().at(-1)]).toEqual(['Half a thought', 'New tab'])
  await click('Close tab: New tab')
  expect(open()).toBe('session:' + first.id)
  await click('New session')
  expect(box()?.value).toBe('Half a thought')
  await enter()
  expect([made(), sessionTabsOf(gateway).ids.length]).toEqual([2, 2])
})

it('opens the session started on a selected profile before returning the next draft to Default', async () => {
  await show()
  await click('New session')
  await pick('ledger')
  await send('خطة السفر إلى أسوان')
  await vi.waitFor(() => expect(open()).toBe('session:' + sessionTabsOf(gateway).ids[0]))
  expect(made()).toBe(1)
  await click('New session')
  expect(workspaceOf(gateway).newProfile).toBe('default')
  expect(box()?.value).toBe('')
})

it('attaches pasted and dropped files, takes them off again, and sends one without words', async () => {
  await show()
  const give = async (event: Event, transfer: 'clipboardData' | 'dataTransfer', name: string) => {
    const file = new File(['x'], name, { type: 'text/plain' })
    Object.defineProperty(event, transfer, { value: { files: [file], types: ['Files'], getData: () => '' } })
    await act(async () => void box()!.dispatchEvent(event))
  }
  const files = () => [...page.querySelectorAll('[aria-label="Files to send"] li')].length
  await give(new Event('paste', { bubbles: true, cancelable: true }), 'clipboardData', 'a.txt')
  await vi.waitFor(() => expect(button('Remove a.txt')).not.toBeNull())
  await give(new Event('drop', { bubbles: true, cancelable: true }), 'dataTransfer', 'b.txt')
  await vi.waitFor(() => expect(files()).toBe(2))
  await click('Remove a.txt')
  expect([files(), made()]).toEqual([1, 0])
  await click('Send first message')
  await vi.waitFor(() => expect([made(), open()]).toEqual([1, 'session:' + workspaceOf(gateway).rows[0].id]))
  await click('New session')
  expect(files()).toBe(0)
})

it('starts on the shared profile, names the model, and offers a Bot’s setup only under Advanced', async () => {
  await show()
  expect(button('Profile for new sessions: Default').textContent).toBe('Advanced')
  expect(page.querySelectorAll('button[aria-label^="Profile for new sessions"]')).toHaveLength(1)
  expect(page.querySelector('button[aria-label^="Model for this session: "]')).not.toBeNull()
  await act(async () => workspaceOf(gateway).chooseProfile('ledger'))
  expect(button('Profile for new sessions: Ledger').textContent).toBe('Ledger')
  await click('New session')
  expect(button('Profile for new sessions: Default')).not.toBeNull()
})

it('finds the page as it was after a reload, and after a look at Bots', async () => {
  await show()
  await click('New session')
  await send('First')
  await click('New session')
  await type('Unsent')
  act(() => root.unmount())
  await show()
  expect([box()?.value, tabs().at(-1), made()]).toEqual(['Unsent', 'New tab', 1])
  await click('Bots')
  await click('Sessions')
  expect([box()?.value, tabs().at(-1), made()]).toEqual(['Unsent', 'New tab', 1])
})

it('stays where you went while it starts, and sends all the same', async () => {
  await show()
  await click('New session')
  await send('First')
  const first = open()
  await click('New session')
  await type('Second')
  const space = workspaceOf(gateway)
  const create = space.create.bind(space)
  let go!: () => void
  vi.spyOn(space, 'create').mockImplementation(async (...given) => {
    await new Promise<void>((resolve) => { go = resolve })
    return create(...given)
  })
  await enter()
  await act(async () => page.querySelector<HTMLElement>('[data-session-tab]')!.click())
  await act(async () => go())
  expect([open(), made()]).toEqual([first, 2])
  await click('New session')
  expect(box()?.value).toBe('')
})

it('is a page of its own on a phone, which Back leaves with the draft kept', async () => {
  await show(true)
  expect(box()).toBeNull()
  for (let press = 0; press < 3; press++) await click('New session')
  expect([made(), box() !== null]).toEqual([0, true])
  await type('على الموبايل')
  await click('Back to sessions')
  await vi.waitFor(() => expect(box()).toBeNull())
  await click('New session')
  expect(box()?.value).toBe('على الموبايل')
  await back()
  await vi.waitFor(() => expect(box()).toBeNull())
  await click('New session')
  await enter()
  expect([made(), open()]).toEqual([1, 'session:' + workspaceOf(gateway).rows[0].id])
  await back()
  await vi.waitFor(() => expect(open()).toBeUndefined())
  expect(box()).toBeNull()
})

const pick = (profile: string) => act(async () => workspaceOf(gateway).chooseProfile(profile))
/** Sends a file whose message waits, as for a voice note's words, and goes on to Ledger's draft. Returns what ends the wait. */
async function sendSlowly() {
  await show()
  await click('New session')
  await type('For Default')
  const paste = new Event('paste', { bubbles: true, cancelable: true })
  Object.defineProperty(paste, 'clipboardData', { value: { files: [new File(['x'], 'a.txt', { type: 'text/plain' })], types: ['Files'], getData: () => '' } })
  await act(async () => void box()!.dispatchEvent(paste))
  await vi.waitFor(() => expect(button('Remove a.txt')).not.toBeNull())
  let heard!: () => void
  vi.spyOn(VoiceNoteRecorder.prototype, 'message').mockImplementation((text) => new Promise((resolve) => { heard = () => resolve(text + ' heard') }))
  await click('Send first message')
  await pick('ledger')
  await type('For Ledger')
  return () => act(async () => heard())
}

it('starts on the profile Send was pressed on when a voice note’s words come after another is picked', async () => {
  const heard = await sendSlowly()
  const create = vi.spyOn(workspaceOf(gateway), 'create')
  await heard()
  await vi.waitFor(() => expect(made()).toBe(1))
  expect(create.mock.calls.map(([profile]) => profile)).toEqual(['default'])
  // Still on Ledger's draft, untouched.
  expect([box()?.value, open()]).toEqual(['For Ledger', undefined])
  await pick('default')
  expect([box()?.value, button('Remove a.txt')]).toEqual(['', null])
})

it('keeps what was written on coming back while the voice note’s words were on their way', async () => {
  const heard = await sendSlowly()
  await pick('default')
  await type('Something new')
  await pick('ledger')
  await heard()
  await vi.waitFor(() => expect(made()).toBe(1))
  await pick('default')
  expect(box()?.value).toBe('Something new')
})

it('keeps the message and says so when it can’t start from behind another profile’s draft', async () => {
  const heard = await sendSlowly()
  const failed = vi.spyOn(toast, 'error')
  vi.spyOn(workspaceOf(gateway), 'create').mockResolvedValue(null)
  await heard()
  await vi.waitFor(() => expect(failed).toHaveBeenCalledOnce())
  expect([box()?.value, page.querySelector('#session-start-note')]).toEqual(['For Ledger', null])
  await pick('default')
  expect([box()?.value, button('Remove a.txt') !== null]).toEqual(['For Default', true])
})

it('puts dictated words in the draft of the profile they were said for', async () => {
  let finish!: (words: string) => void
  const stream = { push() {}, cancel() {}, finish: () => new Promise<string>((resolve) => { finish = resolve }) }
  vi.spyOn(voiceServices(gateway).transcriber, 'stream').mockReturnValue(stream as unknown as TranscriptionStream)
  vi.spyOn(Microphone, 'open').mockResolvedValue({ seconds: 2, stop: async () => null, close() {} } as unknown as Microphone)
  await show()
  await click('New session')
  await type('Default:')
  await click('Dictate through your gateway')
  await vi.waitFor(() => expect(button('Stop dictation')).not.toBeNull())
  await pick('ledger')
  await type('Ledger:')
  await vi.waitFor(() => expect(finish).toBeDefined())
  await act(async () => finish('said for Default'))
  expect(box()?.value).toBe('Ledger:')
  await pick('default')
  expect(box()?.value).toBe('Default: said for Default')
})

it.each(['كلام جديد', 'Default:'])('keeps an edited draft on return when a delayed transcript arrives (%s)', async (replacement) => {
  let finish!: (words: string) => void
  const stream = { push() {}, cancel() {}, finish: () => new Promise<string>((resolve) => { finish = resolve }) }
  vi.spyOn(voiceServices(gateway).transcriber, 'stream').mockReturnValue(stream as unknown as TranscriptionStream)
  vi.spyOn(Microphone, 'open').mockResolvedValue({ seconds: 2, stop: async () => null, close() {} } as unknown as Microphone)
  await show()
  await type('Default:')
  await click('Dictate through your gateway')
  await vi.waitFor(() => expect(button('Stop dictation')).not.toBeNull())
  await pick('ledger')
  await type('Ledger:')
  await vi.waitFor(() => expect(finish).toBeDefined())
  await pick('default')
  await type('')
  await type(replacement)
  await act(async () => finish('late words'))
  expect(box()?.value).toBe(replacement)
  await pick('ledger')
  expect(box()?.value).toBe('Ledger:')
})

it('keeps exactly one mic while changing profiles and toggling between typing and an empty box', async () => {
  const errors = vi.spyOn(console, 'error')
  await show()
  for (const profile of ['ledger', 'default', 'ledger', 'default']) {
    await pick(profile)
    for (const text of ['Hello', '', 'رسالة', '']) {
      await type(text)
      expect(page.querySelectorAll('[data-slot="dictation"]')).toHaveLength(1)
      expect(page.querySelectorAll('button[aria-label="Dictate through your gateway"]')).toHaveLength(1)
    }
  }
  expect(errors.mock.calls.filter((args) => String(args[0]).includes('same key'))).toEqual([])
})

it('picks a model and closes back to the page, all from one button, for this session only', async () => {
  await show()
  const trigger = () => page.querySelector<HTMLButtonElement>('button[aria-label^="Model for this session: "]')!
  const before = trigger().getAttribute('aria-label')
  await act(async () => trigger().click())
  const provider = document.querySelector<HTMLButtonElement>('button[aria-label^="Provider: "]')!
  await act(async () => void provider.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })))
  const service = document.querySelector<HTMLElement>('[role=menuitemradio][aria-label="OpenRouter"]')!
  await act(async () => service.click())
  await act(async () => document.querySelector<HTMLElement>('[role=option]')!.click())
  expect(trigger().getAttribute('aria-label')).not.toBe(before)
  expect(document.querySelector('[role=listbox]')).not.toBeNull()
  const reset = [...document.querySelectorAll('button')].find((item) => (item.getAttribute('aria-label') ?? item.textContent) === 'Use profile default')!
  await act(async () => reset.click())
  expect(trigger().getAttribute('aria-label')).toBe(before)
  expect(document.querySelector('[role=option][aria-selected=true]')).not.toBeNull()
  expect(made()).toBe(0)
})
