// @vitest-environment jsdom
/** Connect Phone by QR: what its code holds, and its ways in (src/features/connectPhone). */
import { createRequire } from 'node:module'
import jsQR from 'jsqr'
import { act, type ReactNode, StrictMode } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { MemoryRouter } from 'react-router'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { makeDemoGateway } from '@/demo'
import { ConnectPhoneSection } from '@/features/connectPhone/ConnectPhone'
import { findSettings } from '@/features/settings/settingsIndex'
import { GatewayStatusButton } from '@/features/sidebar/GatewayStatusButton'
import { dropPairingFragment } from '@/lib/pairingFragment'
import { phoneOrigin, phoneWebApp, publicOrigin } from '@/lib/phoneOrigin'
import type { AppModel } from '@/model/AppModel'
import { AppProvider } from '@/model/react'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})

const address = 'https://bot.example.ts.net'
const code = 'Ab_-'.repeat(10) + 'xyz'
const other = 'Z'.repeat(43)
const base = '/api/iolite/pairings'
/** What the server answers for each of the three calls. */
let answers: Record<string, () => Response>
const asked = vi.fn(async (url: string, _init: RequestInit) => answers[url]())
const callsTo = (url: string) => asked.mock.calls.filter(([to]) => to === url).map(([, init]) => init.body)
const older = () => (answers[base] = () => new Response('404 Not Found', { status: 404 }))
const copied = vi.fn(async (_text: string) => undefined)
let root: Root

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  vi.stubGlobal('isSecureContext', true)
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', address)
  Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: copied } })
  // The page's own address names a chat, which mustn't reach the code.
  window.history.replaceState(null, '', '/g/g1/c/private-chat?at=5')
  answers = {
    [base]: () => Response.json({ code, expires_in: 120, origin: address }),
    [base + '/status']: () => Response.json({ status: 'pending' }),
    [base + '/cancel']: () => Response.json({ ok: true })
  }
  asked.mockClear()
  vi.stubGlobal('fetch', asked)
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
  window.history.replaceState(null, '', '/')
  Reflect.deleteProperty(navigator, 'clipboard')
  vi.useRealTimers()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
  vi.unstubAllEnvs()
  copied.mockReset()
})

const show = (node: ReactNode) => act(async () => root.render(node))
const named = (role: string, text: string) => [...document.querySelectorAll<HTMLElement>(role)].find((item) => item.textContent?.includes(text))
const dialog = () => document.querySelector<HTMLElement>('[role=dialog]')
const openFromSettings = async () => {
  await show(<ConnectPhoneSection />)
  await act(async () => named('button', 'Connect Phone by QR')!.click())
}

/** Reads the drawn picture as a camera would, on the white card around it. */
function scan(source: string): string | undefined {
  // The PNG reader `qrcode` itself uses.
  const { PNG } = createRequire(createRequire(import.meta.url).resolve('qrcode'))('pngjs') as { PNG: { sync: { read(data: Buffer): { width: number; height: number; data: Buffer } } } }
  const png = PNG.sync.read(Buffer.from(source.split(',')[1], 'base64'))
  const edge = 48
  const width = png.width + edge * 2
  const height = png.height + edge * 2
  const card = new Uint8ClampedArray(width * height * 4).fill(255)
  for (let y = 0; y < png.height; y++) card.set(png.data.subarray(y * png.width * 4, (y + 1) * png.width * 4), ((y + edge) * width + edge) * 4)
  return jsQR(card, width, height)?.data
}

it('prefers the build’s address, takes a tailnet page’s own, and trusts nothing else', () => {
  expect(phoneWebApp({ origin: 'http://localhost:9186' })).toBe(address)
  expect(phoneWebApp({ origin: 'https://other.example.ts.net' })).toBe(address)
  for (const unset of ['', 'http://bot.example.com', `${address}/?token=1`]) {
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', unset)
    expect(phoneWebApp({ origin: 'https://other.example.ts.net' })).toBe('https://other.example.ts.net')
    for (const origin of ['http://localhost:9186', 'http://other.example.ts.net', 'https://other.example.ts.net:8443', 'https://bot.example.com', 'null']) expect(phoneWebApp({ origin }), origin).toBeNull()
  }
})

const drawn = () =>
  vi.waitFor(() => {
    const found = dialog()!.querySelector('img')
    expect(found).not.toBeNull()
    return found!
  })

it('draws a code the phone reads as the address and its one-time code', async () => {
  await openFromSettings()
  expect(scan((await drawn()).src)).toBe(`${address}/#iolite-pair=${code}`)
  expect(dialog()!.textContent).toMatch(/Expires in (2:00|1:5\d)/)
  expect(callsTo(base)).toEqual(['{}'])
})

it('still scans with the longest address a phone may have', async () => {
  const longest = 'https://' + `${'a'.repeat(63)}.`.repeat(3) + `${'b'.repeat(54)}.ts.net`
  expect(longest.length).toBeLessThanOrEqual(261)
  expect(longest.length).toBeGreaterThanOrEqual(260)
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', longest)
  answers[base] = () => Response.json({ code, expires_in: 120, origin: longest })
  await openFromSettings()
  expect(scan((await drawn()).src)).toBe(`${longest}/#iolite-pair=${code}`)
})

it('keeps the code out of words, links, storage, the clipboard, the address and the console', async () => {
  const said = (['log', 'info', 'warn', 'error', 'debug'] as const).map((name) => vi.spyOn(console, name))
  await openFromSettings()
  const image = await drawn()
  expect(document.documentElement.outerHTML).not.toContain(code)
  expect(document.documentElement.outerHTML).not.toContain('iolite-pair')
  expect(dialog()!.querySelector('a')).toBeNull()
  expect(named('button', 'Copy')).toBeUndefined()
  expect(image.draggable).toBe(false)
  await act(async () => named('button', 'New Code')!.click())
  await act(async () => document.querySelector<HTMLElement>('[data-slot=dialog-close]')!.click())
  expect(JSON.stringify([{ ...localStorage }, { ...sessionStorage }, window.location.href, copied.mock.calls, said.flatMap((spy) => spy.mock.calls.map(String))])).not.toContain(code)
})

it('asks only on opening, once even when React opens it twice, and cancels on closing', async () => {
  await show(<StrictMode><ConnectPhoneSection /></StrictMode>)
  expect(asked).not.toHaveBeenCalled()
  await act(async () => named('button', 'Connect Phone by QR')!.click())
  await drawn()
  expect(callsTo(base)).toHaveLength(1)
  await act(async () => document.querySelector<HTMLElement>('[data-slot=dialog-close]')!.click())
  expect(callsTo(base + '/cancel')).toEqual([JSON.stringify({ code })])
  expect(document.querySelector('img')).toBeNull()
})

it('cancels when the page goes away', async () => {
  await openFromSettings()
  await drawn()
  await act(async () => void window.dispatchEvent(new Event('pagehide')))
  expect(callsTo(base + '/cancel')).toEqual([JSON.stringify({ code })])
  expect(asked.mock.lastCall![1].keepalive).toBe(true)
  expect(dialog()!.textContent).toContain('This code expired')
})

it('says the phone is connected, and offers another code', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'setInterval', 'clearTimeout', 'clearInterval', 'Date'] })
  await openFromSettings()
  answers[base + '/status'] = () => Response.json({ status: 'paired' })
  await act(async () => void (await vi.advanceTimersByTimeAsync(2100)))
  expect(dialog()!.textContent).toContain('Your phone is connected')
  answers[base] = () => Response.json({ code: other, expires_in: 120, origin: address })
  await act(async () => named('button', 'Connect Another')!.click())
  expect(callsTo(base)).toHaveLength(2)
})

it('replaces an expired code only when asked', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'setInterval', 'clearTimeout', 'clearInterval', 'Date'] })
  await openFromSettings()
  await act(async () => void (await vi.advanceTimersByTimeAsync(121_000)))
  expect(dialog()!.textContent).toContain('This code expired')
  expect(dialog()!.querySelector('img')).toBeNull()
  expect(callsTo(base)).toHaveLength(1)
  await act(async () => named('button', 'New Code')!.click())
  expect(callsTo(base)).toHaveLength(2)
})

it.each([
  [401, 'Sign in again'],
  [403, 'Not allowed'],
  [429, 'Too many codes'],
  [500, 'Couldn’t make a code']
])('shows an error for a %i, never the bare address', async (status, title) => {
  answers[base] = () => new Response(null, { status })
  await openFromSettings()
  await vi.waitFor(() => expect(dialog()!.textContent).toContain(title))
  expect(dialog()!.querySelector('img')).toBeNull()
  expect(dialog()!.textContent).not.toContain(address)
  expect(named('button', 'Try Again')).toBeDefined()
})

it('asks no server in the demo', async () => {
  await show(<ConnectPhoneSection demo />)
  await act(async () => named('button', 'Connect Phone by QR')!.click())
  expect(scan((await drawn()).src)).toContain('https://demo.example.ts.net/#iolite-pair=')
  expect(dialog()!.textContent).toContain('This is the demo')
  expect(asked).not.toHaveBeenCalled()
})

it('drops a code a phone’s Camera opened as a page, and leaves other fragments', () => {
  window.history.replaceState(null, '', `/?a=1#iolite-pair=${code}`)
  dropPairingFragment()
  expect(window.location.pathname + window.location.search + window.location.hash).toBe('/?a=1')
  window.history.replaceState(null, '', '/#notes')
  dropPairingFragment()
  expect(window.location.hash).toBe('#notes')
})

it('draws an older server’s bare address, with nothing of the open chat', async () => {
  older()
  await openFromSettings()
  const image = await drawn()
  expect(image.src).toMatch(/^data:image\/png/)
  expect(scan(image.src)).toBe(address)
  expect(image.alt).toBe(`QR code that opens ${address}`)
  expect(dialog()!.innerHTML).not.toContain('private-chat')
})

it('names and describes the dialog, and opens and copies an older server’s address', async () => {
  older()
  await openFromSettings()
  const text = (attribute: string) => document.getElementById(dialog()!.getAttribute(attribute)!)?.textContent
  expect(text('aria-labelledby')).toBe('Connect your phone')
  expect(text('aria-describedby')).toContain('on your phone')
  const link = named('a', 'Open') as HTMLAnchorElement
  expect([link.getAttribute('href'), link.target, link.rel]).toEqual([address, '_blank', 'noreferrer'])
  await act(async () => named('button', 'Copy Link')!.click())
  expect(copied.mock.calls).toEqual([[address]])
  expect(dialog()!.querySelector('[role=status]')?.textContent).toBe('Link copied')
})

it('says so when the browser refuses to copy', async () => {
  older()
  copied.mockRejectedValue(new Error('refused'))
  await openFromSettings()
  await act(async () => named('button', 'Copy Link')!.click())
  expect(dialog()!.querySelector('[role=status]')?.textContent).toContain('Couldn’t copy')
})

it('explains what to do when an older server has no address to trust', async () => {
  older()
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', '')
  await openFromSettings()
  await vi.waitFor(() => expect(dialog()!.textContent).toContain('.ts.net'))
  expect(dialog()!.querySelector('img')).toBeNull()
})

it.each(['scan', 'android', 'ربط الهاتف'])('is found in Settings by “%s”', (query) => {
  expect(findSettings(query, false, null).map((entry) => entry.title)).toContain('Connect Phone by QR')
})

async function openGatewayMenu() {
  const gateway = makeDemoGateway({ id: 'demo-work', name: 'Work', address: 'https://hermes.example.com', signedIn: true }, Date.now(), new URLSearchParams())
  const app = { subscribe: () => () => undefined, snapshot: () => 0, gateways: [], signedIn: [], gatewaysWithNews: new Set(), canAddGateway: false, active: gateway, model: () => gateway } as unknown as AppModel
  await show(
    <MemoryRouter>
      <AppProvider app={app}>
        <TooltipProvider>
          <GatewayStatusButton app={app} gateway={gateway} />
        </TooltipProvider>
      </AppProvider>
    </MemoryRouter>
  )
  await act(async () => void document.querySelector('button')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })))
}

it('opens from the sidebar’s gateway menu', async () => {
  await openGatewayMenu()
  await act(async () => named('[role=menuitem]', 'Connect Phone by QR')!.click())
  expect(dialog()?.textContent).toContain('Connect your phone')
})

const pinned = 'https://iolite.example.org'
const typed = 'ABCD2345WXYZ'
/** A build with a public address, and a server that makes both kinds of code. */
const openPublic = async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pinned)
  answers[base] = () => Response.json({ code: asked.mock.lastCall![1].body === '{"kind":"browser"}' ? typed : code, expires_in: 120, origin: pinned })
  await openFromSettings()
}
const toComputer = () => act(async () => named('button', 'Sign In on Another Computer')!.click())
const shown = () => dialog()!.querySelector('[data-secret]')?.textContent

it('takes a public address only from the build, and only a clean one', () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pinned)
  expect([publicOrigin(), phoneOrigin(), phoneWebApp({ origin: 'https://other.example.ts.net' })]).toEqual([pinned, pinned, pinned])
  const bad = [
    '', 'http://iolite.example.org', pinned + '/', pinned + '/x', pinned + '?a', pinned + '#a', pinned + ':443', pinned + '.', pinned + '\n', ' ' + pinned, 'https://me:pw@iolite.example.org',
    'https://Iolite.example.org', 'https://*.example.org', 'https://iolite', 'https://localhost', 'https://iolite.localhost', 'https://iolite.local', 'https://100.101.102.103', 'https://[::1]',
    'https://ts.net', 'https://-a.example.org', 'https://a..example.org', 'https://' + 'a'.repeat(64) + '.example.org'
  ]
  for (const value of bad) {
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', value)
    expect(phoneOrigin(), value).toBeNull()
  }
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', address)
  expect([publicOrigin(), phoneOrigin()]).toEqual([null, address])
})

it('offers no computer code in a private build or the demo', async () => {
  await openFromSettings()
  await drawn()
  expect(named('button', 'Another Computer')).toBeUndefined()
  expect(dialog()!.textContent).toContain('Tailscale')
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pinned)
  await show(<ConnectPhoneSection key="demo" demo />)
  await act(async () => named('button', 'Connect Phone by QR')!.click())
  expect(dialog()!.textContent).toContain('This is the demo')
  expect(named('button', 'Another Computer')).toBeUndefined()
})

it('opens with the QR code at a public address too, and says nothing of Tailscale', async () => {
  await openPublic()
  expect(scan((await drawn()).src)).toBe(`${pinned}/#iolite-pair=${code}`)
  expect(dialog()!.textContent).not.toContain('Tailscale')
  expect(callsTo(base)).toEqual(['{}'])
})

it('swaps the QR code for one to type and back, taking each back first', async () => {
  await openPublic()
  await drawn()
  await toComputer()
  await vi.waitFor(() => expect(shown()).toBe('ABCD 2345 WXYZ'))
  expect(dialog()!.querySelector('img')).toBeNull()
  expect(dialog()!.textContent).toContain('iolite.example.org')
  expect(document.getElementById(dialog()!.getAttribute('aria-labelledby')!)?.textContent).toBe('Sign in on another computer')
  await act(async () => named('button', 'Back to QR Code')!.click())
  await drawn()
  expect(asked.mock.calls.filter(([to]) => to !== base + '/status').map(([to, init]) => [to, init.body])).toEqual([
    [base, '{}'],
    [base + '/cancel', JSON.stringify({ code })],
    [base, '{"kind":"browser"}'],
    [base + '/cancel', JSON.stringify({ code: typed })],
    [base, '{}']
  ])
})

it('only shows the typed code: no link, copy, storage, log or spoken status', async () => {
  const said = (['log', 'info', 'warn', 'error', 'debug'] as const).map((name) => vi.spyOn(console, name))
  await openPublic()
  await toComputer()
  await vi.waitFor(() => expect(shown()).toBeDefined())
  expect(dialog()!.querySelector('a')).toBeNull()
  expect(named('button', 'Copy')).toBeUndefined()
  expect(dialog()!.querySelector('[role=status]')!.textContent).toBe('The code is ready. Waiting for your other computer.')
  const kept = JSON.stringify([{ ...localStorage }, { ...sessionStorage }, window.location.href, copied.mock.calls, said.flatMap((spy) => spy.mock.calls.map(String))])
  for (const form of [typed, 'ABCD 2345']) expect(kept).not.toContain(form)
  await act(async () => document.querySelector<HTMLElement>('[data-slot=dialog-close]')!.click())
  expect(callsTo(base + '/cancel').at(-1)).toBe(JSON.stringify({ code: typed }))
  expect(document.documentElement.outerHTML).not.toContain('ABCD 2345')
  // The next opening is the phone's again.
  await act(async () => named('button', 'Connect Phone by QR')!.click())
  await drawn()
  expect(callsTo(base).at(-1)).toBe('{}')
})

it('says when the other computer is signed in', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'setInterval', 'clearTimeout', 'clearInterval', 'Date'] })
  await openPublic()
  await toComputer()
  answers[base + '/status'] = () => Response.json({ status: 'paired' })
  await act(async () => void (await vi.advanceTimersByTimeAsync(2100)))
  expect(dialog()!.textContent).toContain('That computer is signed in')
})

it('offers no bare address or other sign-in when a public server is older', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pinned)
  older()
  await openFromSettings()
  await vi.waitFor(() => expect(dialog()!.textContent).toContain('Update your server'))
  expect(dialog()!.querySelector('img, a')).toBeNull()
  expect(dialog()!.textContent).not.toMatch(/Tailscale|ts\.net|password/i)
})
