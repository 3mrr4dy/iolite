// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { MemoryRouter, useLocation } from 'react-router'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import type { ShellUI } from '@/features/shell/ShellContext'
import { showSessionTools } from '@/features/thread/SessionTools'
import { connectionSummary } from '@/model/chat/sessionTools'
import { makeContact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { Observable } from '@/model/observable'

let root: Root
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(() => {
  act(() => root.unmount())
  document.body.innerHTML = ''
  vi.unstubAllGlobals()
})

const details = (profile: string) => ({ profile })

class FakeGateway extends Observable {
  id = 'g'
  isDemo = false
  contacts = [makeContact({ id: 'main', name: 'Main', details: details('default') }), makeContact({ id: 'scout-bot', name: 'Scout', details: details('scout') })]
  session = makeContact({ id: 'session:1', name: 'Chat', details: details('scout') })
  request = vi.fn<(method: string, params: { profile: string }) => Promise<unknown>>()
  link = { request: this.request }
  onlineLink: typeof this.link | null = this.link
  thread = Object.assign(new Observable(), { sessionId: 'live' as string | null })
  contact(id: string) { return [...this.contacts, this.session].find(item => item.id === id) }
  existingThread() { return this.thread }
  update(change: () => void) { change(); this.changed() }
}

let address: ReturnType<typeof useLocation>
function Address() { address = useLocation(); return null }

async function show(gateway: FakeGateway, id: string) {
  const close = vi.fn()
  const shell = { showDialog: (render: (close: () => void) => React.ReactNode) => root.render(<MemoryRouter initialEntries={['/g/g/chat?x=1']}>{render(close)}<Address /></MemoryRouter>) }
  await act(async () => showSessionTools(shell as unknown as ShellUI, gateway as unknown as GatewayModel, id))
  return close
}
const press = (name: string) => act(async () => [...document.querySelectorAll('button')].find(item => item.textContent === name)!.click())
const statusCalls = (gateway: FakeGateway) => gateway.request.mock.calls.filter(([method]) => method === 'mcp.servers.status')

it('keeps only names, states and tool counts from the reply', () => {
  expect(connectionSummary({ servers: [
    { name: 'One', tools: 4, connected: true, source: 'private' },
    { name: 'Two', tools: [{ name: 'x', args: 'private' }], connected: true },
    { name: 'Three', connected: true, needs_auth: true },
    { name: 'Four', connected: true, disabled: true },
    { name: 'Five', connected: false, status: 'failed', error: 'private' },
    { tools: 2 }
  ] })).toEqual([
    { name: 'One', state: 'connected', tools: 4 },
    { name: 'Two', state: 'connected', tools: 1 },
    { name: 'Three', state: 'signIn', tools: undefined },
    { name: 'Four', state: 'off', tools: undefined },
    { name: 'Five', state: 'failed', tools: undefined }
  ])
  expect(() => connectionSummary({})).toThrow()
})

it('shows a session’s profile connections when its chat can’t be read, and manages that profile’s Bot', async () => {
  const gateway = new FakeGateway()
  gateway.request.mockImplementation(async method => {
    if (method === 'session.info') throw new Error('gone')
    return { servers: [{ name: 'Files', tools: 4, connected: true }] }
  })
  const close = await show(gateway, 'session:1')
  expect(statusCalls(gateway)).toEqual([['mcp.servers.status', { profile: 'scout' }]])
  expect(document.body.textContent).toContain('Couldn’t read this chat’s tools')
  expect(document.body.textContent).toContain('Connected · 4 tools')
  await press('Manage Apps')
  expect(close).toHaveBeenCalled()
  expect(address.pathname + address.search).toBe('/settings/bots?bot=scout-bot&section=apps')
  expect(address.state).toEqual({ from: '/g/g/chat?x=1' })
})

it('keeps the chat’s tools when connections fail, and refreshes only connections', async () => {
  const gateway = new FakeGateway()
  let works = false
  gateway.request.mockImplementation(async method => {
    if (method === 'session.info') return { enabled_toolsets: ['web'], tool_count: 2 }
    if (!works) throw new Error('unknown method')
    return { servers: [] }
  })
  await show(gateway, 'main')
  expect(document.body.textContent).toContain('2 tools loaded')
  expect(document.body.textContent).toContain('Couldn’t read this profile’s connections')
  works = true
  await press('Refresh')
  expect(document.body.textContent).toContain('No connections are set up')
  expect(gateway.request.mock.calls.filter(([method]) => method === 'session.info')).toHaveLength(1)
})

it('drops an answer from before a reconnect or another profile', async () => {
  const gateway = new FakeGateway()
  const answers: ((value: unknown) => void)[] = []
  gateway.request.mockImplementation(method => method === 'session.info' ? Promise.resolve({ tool_count: 0 }) : new Promise(resolve => answers.push(resolve)))
  await show(gateway, 'session:1')
  await act(async () => gateway.update(() => { gateway.onlineLink = null }))
  expect(document.body.textContent).toContain('The gateway is offline')
  await act(async () => gateway.update(() => { gateway.onlineLink = gateway.link }))
  await act(async () => gateway.update(() => { gateway.session = { ...gateway.session, details: details('default') } }))
  expect(statusCalls(gateway).map(([, params]) => params.profile)).toEqual(['scout', 'scout', 'default'])
  await act(async () => { answers[0]({ servers: [{ name: 'Old' }] }); answers[1]({ servers: [{ name: 'Old' }] }) })
  expect(document.body.textContent).toContain('Checking connections')
  await act(async () => answers[2]({ servers: [{ name: 'New', connected: true }] }))
  expect(document.body.textContent).toContain('New')
  expect(document.body.textContent).not.toContain('Old')
})
