// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { AppDetail } from '@/features/apps/AppDetail'
import { accountWords, connectorStatus, oneSignIn } from '@/features/apps/ConnectorConnect'
import { ConnectorDetail } from '@/features/apps/ConnectorDetail'
import { type Connector, ConnectorList } from '@/model/apps/ConnectorList'
import { makeServer } from '@/model/apps/mcpServer'
import { MCPServerList } from '@/model/apps/MCPServerList'

vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })

let root: Root
beforeEach(() => {
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
})

const account = (alias: string, active = true, isNewest = false) => ({ id: alias, alias, label: `${alias}@example.com`, status: active ? 'active' : 'expired', active, isNewest })
const mail = (more: Partial<Connector> = {}): Connector => {
  const accounts = more.accounts ?? [account('home'), account('work', false)]
  return { slug: 'mail', name: 'Mail', isConnected: true, accounts, accountIds: accounts.map((item) => item.id), ...more }
}
const button = (name: string) => [...document.querySelectorAll<HTMLButtonElement>('button')].find((item) => (item.getAttribute('aria-label') ?? item.textContent) === name)
const press = (name: string) => act(async () => button(name)!.click())

async function show(connector: Connector) {
  const list = new ConnectorList('ops', () => null)
  list.showDemo([connector])
  const draw = () => act(async () => root.render(<ConnectorDetail list={list} connector={list.connectors[0]!} agentName="Atlas" close={() => {}} />))
  await draw()
  return { list, draw, signIn: vi.spyOn(list, 'signIn').mockResolvedValue() }
}
async function type(label: string, text: string) {
  const input = document.querySelector<HTMLInputElement>(`input[aria-label="${label}"]`)!
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, text)
    input.dispatchEvent(new Event('input', { bubbles: true }))
  })
}

it('signs in again only to the account that needs it, and asks before replacing one that works', async () => {
  const { signIn } = await show(mail())
  await press('Sign in again to work')
  expect(signIn.mock.calls.map((call) => call[1])).toEqual([{ kind: 'again', id: 'work' }])
  await press('Change the sign-in of home')
  expect(signIn).toHaveBeenCalledTimes(1)
  expect(document.body.textContent).toContain('Your other Mail accounts stay as they are.')
  await press('Change Sign-In')
  expect(signIn.mock.calls[1]?.[1]).toEqual({ kind: 'again', id: 'home' })
})

it('adds another under a name of its own', async () => {
  const { signIn } = await show(mail())
  await press('Add Another Account…')
  await type('Name for the new Mail account', 'work')
  expect(document.body.textContent).toContain('Another account is already called “work”.')
  expect(button('Sign In')!.disabled).toBe(true)
  await type('Name for the new Mail account', 'Client A')
  await press('Sign In')
  expect(signIn.mock.calls.map((call) => call[1])).toEqual([{ kind: 'add', alias: 'client-a' }])
})

it('says so when an app takes one account', async () => {
  await show(mail({ multipleAccounts: false, accounts: [account('home')] }))
  expect(button('Add Another Account…')).toBeUndefined()
  expect(document.body.textContent).toContain('Mail takes one account here.')
})

it('says how the Bot is told which account to use, only when there’s a choice', async () => {
  const { draw, list } = await show(mail())
  expect(document.body.textContent).not.toContain('which account to use')
  list.connectors = [mail({ accounts: [account('home'), account('work', true, true)] })]
  await draw()
  expect(document.body.textContent).toContain('like “use home”. If you don’t, Hermes may use the newest one (work).')
})

it('shows the sign-in beside its own account', async () => {
  const { list, draw } = await show(mail())
  list.connecting.set('mail#work', { kind: 'failed', message: 'The vendor said no.' })
  await draw()
  const rows = [...document.querySelectorAll('li')].map((row) => row.textContent)
  expect(rows[0]).not.toContain('The vendor said no.')
  expect(rows[1]).toContain('The vendor said no.')
})

it('never picks an account for one button when there are several', () => {
  expect(oneSignIn(mail())).toBeNull()
  expect(oneSignIn(mail({ accounts: [account('home', false)] }))).toEqual({ kind: 'again', id: 'home' })
  expect(oneSignIn(mail({ accounts: [], isConnected: false }))).toEqual({ kind: 'first' })
})

it('reports a lapsed account beside a working one, and finds either by name', () => {
  const list = new ConnectorList('ops', () => null)
  expect(connectorStatus(list, mail())).toEqual({ words: '1 of 2 accounts needs signing in again', isProblem: true })
  expect(accountWords(mail())).toContain('work@example.com')
})

it('lists an MCP server’s accounts and starts another from this one', async () => {
  const list = new MCPServerList('ops', { http: () => null, rpc: () => null, sessionId: () => null, isUnencrypted: () => false })
  const url = 'https://mcp.example.com/mcp'
  list.servers = [makeServer({ name: 'linear', url, enabled: false }), makeServer({ name: 'linear-client', url, enabled: false })]
  const open = vi.fn()
  const addAnother = vi.fn()
  await act(async () => root.render(<AppDetail list={list} server={list.servers[0]!} agentName="Atlas" close={() => {}} open={open} addAnother={addAnother} />))
  expect(document.body.textContent).toContain('Accounts · 2')
  await press('Show linear-client')
  expect(open).toHaveBeenCalledWith('linear-client')
  await press('Add Another Account…')
  expect(addAnother).toHaveBeenCalledWith(list.servers[0])
})
