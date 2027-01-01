// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({ toast: Object.assign(vi.fn(), { error: vi.fn() }), start: vi.fn(), searched: vi.fn() }))
vi.mock('sonner', () => ({ toast: mocks.toast }))
vi.mock('@/features/sessionWorkspace/useSessionMessageSearch', () => ({
  useSessionMessageSearch: (_rows: unknown, text: string) => {
    mocks.searched(text)
    return { on: false, searching: false, hits: [], term: text, start: mocks.start }
  }
}))
vi.mock('@/features/sessionWorkspace/SessionMessageResults', () => ({ SessionMessageResults: () => <p>Search messages</p> }))
import { continueElsewhere, isLoopback, pastedSession } from '@/features/sessionWorkspace/handOff'
import { sessionMenu, SessionSidebar, type WorkspaceRow } from '@/features/sessionWorkspace/SessionSidebar'
import { tailnetOrigin } from '@/lib/phoneOrigin'

const id = '@work:alpha'
const secure = { origin: 'https://bot.example.com', hostname: 'bot.example.com' }
const mac = { origin: 'http://localhost:9186', hostname: 'localhost' }
const row = (key: string, more: Partial<WorkspaceRow> = {}): WorkspaceRow =>
  ({ id: key, title: `Title ${key}`, preview: '', updatedAt: Date.now(), pinned: false, archived: false, running: false, profile: 'default', ...more })

let writeText: ReturnType<typeof vi.fn>
let root: Root | undefined
beforeEach(() => {
  writeText = vi.fn(async () => undefined)
  vi.stubGlobal('isSecureContext', true)
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', '')
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText } })
})
afterEach(async () => {
  await act(async () => root?.unmount())
  root = undefined
  Reflect.deleteProperty(navigator, 'share')
  Reflect.deleteProperty(navigator, 'clipboard')
  vi.unstubAllGlobals()
  vi.unstubAllEnvs()
  vi.clearAllMocks()
  document.body.replaceChildren()
})
const canShare = (share: () => Promise<void>) => {
  const mock = vi.fn(share)
  Object.defineProperty(navigator, 'share', { configurable: true, value: mock })
  return mock
}

it('copies a link that reads back as the same session', async () => {
  await continueElsewhere('g1', id, false, secure)
  const link = writeText.mock.calls[0][0] as string
  expect(link).toBe('https://bot.example.com/g/g1/sessions/%40work%3Aalpha')
  expect(pastedSession(` ${link}\n`)).toBe(id)
})

it('never hands out a localhost link, even where sharing works', async () => {
  const share = canShare(async () => undefined)
  await continueElsewhere('g1', id, true, mac)
  const code = writeText.mock.calls[0][0] as string
  expect(code).not.toMatch(/localhost|http/)
  expect(pastedSession(code)).toBe(id)
  expect(share).not.toHaveBeenCalled()
  expect(mocks.toast).toHaveBeenCalledWith('Session code copied', { description: expect.stringContaining('draft stays on this device') })
  for (const host of ['127.0.0.1', '[::1]', 'bot.localhost']) expect(isLoopback(host), host).toBe(true)
  for (const host of ['100.101.102.103', 'bot.tail.ts.net']) expect(isLoopback(host), host).toBe(false)
})

it('links to the build’s phone address from localhost, and only from there', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://bot.example.ts.net')
  await continueElsewhere('g1', id, false, mac)
  await continueElsewhere('g1', id, false, secure)
  expect(writeText.mock.calls.flat()).toEqual([
    'https://bot.example.ts.net/g/g1/sessions/%40work%3Aalpha',
    'https://bot.example.com/g/g1/sessions/%40work%3Aalpha'
  ])
  expect(pastedSession(writeText.mock.calls[0][0] as string)).toBe(id)
})

it('links to a public address the build names', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
  await continueElsewhere('g1', id, false, mac)
  expect(writeText).toHaveBeenCalledWith('https://iolite.example.org/g/g1/sessions/%40work%3Aalpha')
})

it('keeps the code when the build’s phone address isn’t a clean tailnet origin', async () => {
  const bad = [
    undefined, '', 'http://bot.example.ts.net', 'https://bot.example.ts.net/', 'https://bot.example.ts.net/x', 'https://bot.example.ts.net?a', 'https://bot.example.ts.net#a',
    'https://bot.example.ts.net:443', 'https://me:pw@bot.example.ts.net', 'https://Bot.example.ts.net', 'HTTPS://bot.example.ts.net', ' https://bot.example.ts.net', 'https://bot.example.ts.net\n',
    'https://ts.net', 'https://.ts.net', 'https://bot..ts.net', 'https://bot.example.ts.net.', 'https://evilts.net', 'https://bot.ts.net.example.com', 'https://bot.example.com\\.ts.net', 'https://localhost', 'https://100.101.102.103'
  ]
  for (const value of bad) expect(tailnetOrigin(value), String(value)).toBeNull()
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://bot.example.ts.net/')
  await continueElsewhere('g1', id, false, mac)
  expect(writeText).toHaveBeenCalledWith('usual-session:%40work%3Aalpha')
})

it('shares the link alone, leaves a cancelled share be, and copies when sharing is refused', async () => {
  const share = canShare(async () => undefined)
  await continueElsewhere('g1', id, false, secure)
  expect(share).toHaveBeenCalledWith({ url: 'https://bot.example.com/g/g1/sessions/%40work%3Aalpha' })
  canShare(async () => { throw new DOMException('', 'AbortError') })
  await continueElsewhere('g1', id, false, secure)
  expect(writeText).not.toHaveBeenCalled()
  canShare(async () => { throw new DOMException('', 'NotAllowedError') })
  await continueElsewhere('g1', id, false, secure)
  expect(writeText).toHaveBeenCalledOnce()
})

it('takes only session links and codes for one', () => {
  for (const text of ['alpha', 'https://example.com/a', 'https://bot.example.com/g/g1/c/scout', 'https://bot.example.com/g/g1/sessions', 'usual-session:', 'usual-session:%E0%A4%A']) expect(pastedSession(text), text).toBeNull()
})

it('is in the menu only when another device could open the session', () => {
  const labels = (handOff: (() => void) | null) => sessionMenu(row('a'), { rename: vi.fn(), pin: vi.fn(), archive: vi.fn(), handOff }).map((entry) => 'label' in entry && entry.label)
  expect(labels(vi.fn())).toContain('Continue on another device')
  expect(labels(null)).not.toContain('Continue on another device')
})

it('finds the session a pasted code names, and Enter opens it without a message search', async () => {
  const onSelect = vi.fn()
  root = createRoot(document.body.appendChild(document.createElement('div')))
  await act(async () => root!.render(
    <SessionSidebar lead={null} phone rows={[row('alpha'), row(id)]} selected={null} loading={false} error={null} offline={null}
      onNew={vi.fn()} onSelect={onSelect} onRetry={vi.fn()} onRename={vi.fn()} onPin={vi.fn()} onArchive={vi.fn()} />
  ))
  const field = document.querySelector<HTMLInputElement>('[aria-label="Search sessions"]')!
  const paste = (text: string) => act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(field, text)
    field.dispatchEvent(new Event('input', { bubbles: true }))
  })
  const enter = () => act(async () => void field.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })))
  await paste('usual-session:%40work%3Aalpha')
  expect([...document.querySelectorAll<HTMLElement>('[data-session-row]')].map((each) => each.dataset.sessionRow)).toEqual([id])
  await enter()
  expect(onSelect).toHaveBeenCalledWith(id)
  await paste('usual-session:missing')
  await enter()
  expect(document.body.textContent).toContain('No matching sessions')
  expect(document.body.textContent).not.toContain('Search messages')
  expect(mocks.start).not.toHaveBeenCalled()
  expect(mocks.searched.mock.calls.flat().join('')).toBe('')
})
