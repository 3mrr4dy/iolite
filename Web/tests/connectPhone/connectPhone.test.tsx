// @vitest-environment jsdom
/** Connect Phone by QR: what its code holds, and its ways in (src/features/connectPhone). */
import { createRequire } from 'node:module'
import jsQR from 'jsqr'
import { act, type ReactNode } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { MemoryRouter } from 'react-router'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { makeDemoGateway } from '@/demo'
import { ConnectPhoneSection } from '@/features/connectPhone/ConnectPhone'
import { findSettings } from '@/features/settings/settingsIndex'
import { GatewayStatusButton } from '@/features/sidebar/GatewayStatusButton'
import { phoneWebApp } from '@/lib/phoneOrigin'
import type { AppModel } from '@/model/AppModel'
import { AppProvider } from '@/model/react'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})

const address = 'https://bot.example.ts.net'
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
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
  window.history.replaceState(null, '', '/')
  Reflect.deleteProperty(navigator, 'clipboard')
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
  for (const unset of ['', 'https://bot.example.com', `${address}/?token=1`]) {
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', unset)
    expect(phoneWebApp({ origin: 'https://other.example.ts.net' })).toBe('https://other.example.ts.net')
    for (const origin of ['http://localhost:9186', 'http://other.example.ts.net', 'https://other.example.ts.net:8443', 'https://bot.example.com', 'null']) expect(phoneWebApp({ origin }), origin).toBeNull()
  }
})

it('draws a code that scans back as the bare address, with nothing of the open chat', async () => {
  await openFromSettings()
  const image = await vi.waitFor(() => {
    const found = dialog()!.querySelector('img')
    expect(found).not.toBeNull()
    return found!
  })
  expect(image.src).toMatch(/^data:image\/png/)
  expect(scan(image.src)).toBe(address)
  expect(image.alt).toBe(`QR code that opens ${address}`)
  expect(dialog()!.innerHTML).not.toContain('private-chat')
})

it('names and describes the dialog, and opens and copies the same address', async () => {
  await openFromSettings()
  const text = (attribute: string) => document.getElementById(dialog()!.getAttribute(attribute)!)?.textContent
  expect(text('aria-labelledby')).toBe('Connect your phone')
  expect(text('aria-describedby')).toContain('phone’s browser')
  const link = named('a', 'Open') as HTMLAnchorElement
  expect([link.getAttribute('href'), link.target, link.rel]).toEqual([address, '_blank', 'noreferrer'])
  await act(async () => named('button', 'Copy Link')!.click())
  expect(copied.mock.calls).toEqual([[address]])
  expect(dialog()!.querySelector('[role=status]')?.textContent).toBe('Link copied')
})

it('says so when the browser refuses to copy', async () => {
  copied.mockRejectedValue(new Error('refused'))
  await openFromSettings()
  await act(async () => named('button', 'Copy Link')!.click())
  expect(dialog()!.querySelector('[role=status]')?.textContent).toContain('Couldn’t copy')
})

it('explains in Settings what’s missing when there’s no address to trust', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://bot.example.com')
  await show(<ConnectPhoneSection />)
  expect(document.querySelector('button')).toBeNull()
  expect(document.body.textContent).toContain('.ts.net')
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

it('isn’t in the gateway menu without an address to trust', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', '')
  await openGatewayMenu()
  expect(named('[role=menuitem]', 'Rename Gateway')).toBeDefined()
  expect(named('[role=menuitem]', 'Connect Phone')).toBeUndefined()
})
