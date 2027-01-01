// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { useProfilePages } from '@/features/profile/extensions'
import { useTools } from '@/features/shell/ChatTools'
import { WhatsAppStatus } from '@/features/whatsapp/WhatsAppPage'
import type { Contact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { type DeskConnection, WhatsAppDesk } from '@/model/whatsapp/WhatsAppDesk'
import { answer, plugins } from './fixtures'

const openProfile = vi.hoisted(() => vi.fn())
vi.mock('@/features/shell/ShellContext', () => ({ useShell: () => ({}) }))
vi.mock('@/features/shell/navigation', () => ({ useShellNavigation: () => ({ openProfile }) }))
vi.mock('@/features/thread/chatMore', () => ({ useChatMoreEntries: vi.fn() }))
vi.mock('@/features/thread/ExportChatSheet', () => ({ askExportChat: vi.fn() }))
vi.mock('@/features/thread/PinnedMessages', () => ({ usePinnedEntries: vi.fn() }))
vi.mock('@/features/screen/ScreenView', () => ({ useScreenButtons: () => ({}) }))
vi.mock('@/features/terminal/TerminalDrawer', () => ({ useTerminalButton: () => null }))

let root: Root
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
  vi.unstubAllGlobals()
})
const text = () => document.body.textContent ?? ''
const refresh = () => document.querySelector<HTMLButtonElement>('button[aria-label="Refresh"]')!

async function show(reply: unknown) {
  const http = vi.fn(async () => reply)
  const connection = { id: {}, http: http as unknown as DeskConnection['http'] }
  const desk = new WhatsAppDesk(() => connection)
  const draw = (online = true) => act(async () => root.render(<TooltipProvider><WhatsAppStatus desk={desk} online={online} /></TooltipProvider>))
  await draw()
  return { desk, http, draw }
}

it('keeps the worker, the queue and the last day apart, and says what they don’t mean', async () => {
  await show(answer())
  for (const words of [
    'Reply workerReady',
    'Ready doesn’t mean WhatsApp itself is online',
    'In the queue now',
    'Waiting2',
    'Interrupted1',
    'Oldest received3 minutes ago',
    '1 of these 4 had already started sending',
    'Updated in the last 24 hours',
    'Sent5',
    'Sent includes reactions, and doesn’t confirm delivery.',
    'Unknown3',
    'Don’t resend',
    'don’t add the two'
  ]) expect(text()).toContain(words)
  for (const words of ['Failed', 'Waiting to try again', 'Not set up']) expect(text()).not.toContain(words)
  expect([...document.querySelectorAll('button')]).toEqual([refresh()])
})

it('says nothing waiting, couldn’t be read and not set up as three different things', async () => {
  const none = { total: 0, waiting: 0, running: 0, retry_wait: 0, lease_expired: 0, fenced: 0, oldest_received_at: null }
  await show(answer({ queue: none, outcomes: null, bridge: 'not_configured', configured: { assistant: false, owner_bridge: false } }))
  expect(text()).toContain('Nothing waiting')
  expect(text()).toContain('Updated in the last 24 hoursCouldn’t be read this time.')
  expect(text()).toContain('Reply workerNot set upReply modelNot set up')
  expect(text()).not.toContain('Private chat')
})

it('reads on opening and on Refresh only, and shows nothing old after the connection drops', async () => {
  vi.useFakeTimers()
  const { http, draw } = await show(answer())
  await act(async () => vi.advanceTimersByTimeAsync(600_000))
  vi.useRealTimers()
  expect(http).toHaveBeenCalledTimes(1)
  await draw(false)
  expect(text()).toContain('The gateway is offline')
  expect(text()).not.toContain('Ready')
  await draw()
  expect(http).toHaveBeenCalledTimes(1)
  await act(async () => refresh().click())
  expect(http).toHaveBeenCalledTimes(2)
  expect(text()).toContain('Reply workerReady')
})

it('offers the page and the tool to the WhatsApp Bot alone, once the plugin is there', async () => {
  const http = vi.fn(async () => plugins)
  const gateway = { id: 'demo', onlineLink: {}, http, linkState: { kind: 'online' } } as unknown as GatewayModel
  function Probe({ contact }: { contact: Contact }) {
    const tools = useTools(gateway, contact)
    const pages = useProfilePages({ gateway, contact })
    return <>{tools.map((tool) => <button key={tool.title} type="button" onClick={tool.open}>{tool.title}</button>)}{pages.map((page) => <i key={page.id}>{page.id}</i>)}</>
  }
  const draw = (id: string) => act(async () => root.render(<Probe contact={{ id, name: id, kind: 'agent' } as unknown as Contact} />))
  await draw('atlas')
  expect(text()).toBe('')
  expect(http).not.toHaveBeenCalled()
  await draw('whatsapp')
  expect(text()).toBe('WhatsApp Statuswhatsapp')
  expect(http.mock.calls).toEqual([['/api/dashboard/plugins?profile=whatsapp']])
  act(() => document.querySelector('button')!.click())
  expect(openProfile).toHaveBeenCalledWith('whatsapp')
  await draw('atlas')
  expect(text()).toBe('')
})
