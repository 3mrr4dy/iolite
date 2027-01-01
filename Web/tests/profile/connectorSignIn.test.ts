/** Several accounts of one app: each sign-in reaches one account, and only Hermes's list makes it a success. */
import { describe, expect, it, vi } from 'vitest'
import { JsonRpcGatewayError } from '@vendor/hermes/json-rpc-channel'
import { ConnectorList, mergeConnectors } from '@/model/apps/ConnectorList'
import { aliasProblem, toAlias } from '@/model/apps/connectorSignIn'
import { FakeLink } from '../model/fakes'

const account = (id: string, more: object = {}) => ({ connection_id: id, connector: 'mail', label: `${id}@example.com`, status: 'active', active: false, ...more })

/** `finish` is what the account list becomes when the vendor's page is done. */
async function setup(rows: object[], finish: (rows: object[]) => object[] = (same) => same, target: object = {}) {
  const link = new FakeLink()
  link.set('online', null)
  let accounts = rows
  link.answers['connectors.list'] = () => ({ available: true, connectors: [{ connector: 'mail', connected: true }] })
  link.answers['connectors.catalog'] = () => ({ connectors: [{ slug: 'mail', name: 'Mail' }] })
  link.answers['connectors.accounts'] = () => ({ accounts })
  link.answers['connectors.connect'] = ({ alias }) => ({ op_id: 'op', targets: [{ name: 'mail', alias, state: 'initiated', connect_url: 'https://portal.example.com/mail' }] })
  link.answers['connectors.operation.status'] = () => {
    accounts = finish(accounts)
    return { op_id: 'op', targets: [{ name: 'mail', state: 'connected', ...target }] }
  }
  const list = new ConnectorList('ops', () => link, 1)
  await list.refresh()
  const connects = () => link.sent.filter((call) => call.method === 'connectors.connect').map((call) => call.params)
  return { link, list, connects, mail: () => list.connectors[0]! }
}
const sender = { owner: { type: 'account' }, profile: 'ops', connectors: ['mail'] }

describe('adding another account', () => {
  it('sends its own name and keeps the accounts there were', async () => {
    const { list, connects, mail } = await setup([account('one', { active: true })], (rows) => [...rows, account('two', { alias: 'work', active: true })])
    const open = vi.fn()
    await list.addAccount(mail(), 'work', open)
    expect(connects()).toEqual([{ ...sender, alias: 'work' }])
    expect(open.mock.calls).toEqual([['https://portal.example.com/mail']])
    expect(mail().accounts?.map((item) => [item.id, item.active])).toEqual([['one', true], ['two', true]])
    expect(list.noticeFor('mail')).toBe('Added “work”.')
  })

  it('isn’t done when Hermes answers for the account that already worked', async () => {
    const { list, mail } = await setup([account('one')], undefined, { connection_id: 'one' })
    await list.addAccount(mail(), 'work', () => {})
    expect(list.notice).toBeNull()
    expect(list.attemptsOf('mail')).toMatchObject([{ target: { kind: 'add', alias: 'work' }, state: { kind: 'failed', message: expect.stringContaining('didn’t list a new account called “work”') } }])
    expect(mail().accountIds).toEqual(['one'])
  })

  it('never signs in under a name another device took meanwhile', async () => {
    const { list, link, connects, mail } = await setup([account('one')])
    link.answers['connectors.accounts'] = () => ({ accounts: [account('one'), account('two', { alias: 'work' })] })
    await list.addAccount(mail(), 'work', () => {})
    expect(connects()).toEqual([])
    expect(list.attemptsOf('mail')[0]?.state).toEqual({ kind: 'failed', message: 'Another account is already called “work”.' })
  })

  it('doesn’t fall back to a plain connect on a Hermes without names', async () => {
    const { list, link, connects, mail } = await setup([account('one')])
    link.answers['connectors.connect'] = () => { throw new JsonRpcGatewayError('bad', { code: 4000, data: { reason: 'INVALID_PARAMS' } }) }
    await list.addAccount(mail(), 'work', () => {})
    expect(connects()).toHaveLength(1)
    expect(list.attemptsOf('mail')[0]?.state).toMatchObject({ kind: 'failed', message: expect.stringContaining('Nothing was changed') })
  })

  it('says when the new account is the same sign-in again', async () => {
    const { list, mail } = await setup([account('one', { alias: 'home', label: 'me@example.com' })], (rows) => [...rows, account('two', { alias: 'work', label: 'me@example.com' })])
    await list.addAccount(mail(), 'work', () => {})
    expect(list.notice).toContain('the same Mail sign-in as “home”')
  })
})

describe('signing in to one account again', () => {
  it('names that account and leaves the working one alone', async () => {
    const { list, connects, mail } = await setup([account('one'), account('two', { status: 'expired' })], (rows) => [rows[0]!, account('two')], { connection_id: 'two' })
    await list.reconnectAccount(mail(), 'two', () => {})
    expect(connects()).toEqual([{ ...sender, reconnect: true, connection_id: 'two' }])
    expect(mail().accounts?.map((item) => item.active)).toEqual([true, true])
    expect(list.noticeFor('mail')).toBe('Signed in to “two@example.com” again.')
  })

  it('takes the account Hermes put in its place', async () => {
    const { list, mail } = await setup(
      [account('one'), account('old', { alias: 'work', status: 'expired' })],
      () => [account('one'), account('old', { disabled: true }), account('new', { alias: 'work' })],
      { connection_id: 'new' }
    )
    await list.reconnectAccount(mail(), 'old', () => {})
    expect(mail().accountIds).toEqual(['one', 'new'])
    expect(list.notice).toBe('Signed in to “work” again.')
  })

  it('isn’t done because another account works', async () => {
    const { list, mail } = await setup([account('one'), account('two', { status: 'expired' })])
    await list.reconnectAccount(mail(), 'two', () => {})
    expect(list.notice).toBeNull()
    expect(list.attemptsOf('mail')).toMatchObject([{ target: { kind: 'again', id: 'two' }, state: { kind: 'failed' } }])
  })

  it('stops alone: the sign-in of another account goes on', async () => {
    const { list, link, mail } = await setup([account('one', { status: 'expired' }), account('two', { status: 'expired' })])
    link.answers['connectors.connect'] = ({ connection_id }) => ({ op_id: `op-${connection_id}`, targets: [{ name: 'mail', state: 'initiated', connect_url: 'https://portal.example.com' }] })
    link.answers['connectors.operation.status'] = ({ op_id }) => ({ op_id, targets: [{ name: 'mail', state: 'initiated' }] })
    link.answers['connection.respond'] = () => ({})
    const both = [list.reconnectAccount(mail(), 'one', () => {}), list.reconnectAccount(mail(), 'two', () => {})]
    await vi.waitFor(() => expect(list.attemptsOf('mail').map(({ state }) => state.kind)).toEqual(['waiting', 'waiting']))
    await list.cancelConnecting(mail(), { kind: 'again', id: 'one' })
    expect(list.attemptsOf('mail').map(({ target }) => target)).toEqual([{ kind: 'again', id: 'two' }])
    expect(link.sent.filter((call) => call.method === 'connection.respond').map((call) => call.params!.op_id)).toEqual(['op-one'])
    await list.cancelConnecting(mail(), { kind: 'again', id: 'two' })
    await Promise.all(both)
  })
})

it('reads every working account as working: Hermes marks only the newest as its pick', () => {
  const [mail] = mergeConnectors(null, { connectors: [{ slug: 'mail', multiple_accounts: false }] }, { accounts: [account('one'), account('two', { active: true })] })
  expect(mail!.accounts?.map((item) => [item.active, item.isNewest])).toEqual([[true, false], [true, true]])
  expect(mail!.multipleAccounts).toBe(false)
})

it('takes only names Hermes takes', () => {
  expect(toAlias('Client A_b')).toBe('client-a-b')
  for (const alias of ['work', '2nd', 'a'.repeat(32)]) expect(aliasProblem(alias)).toBeNull()
  for (const alias of ['', '-work', 'الفريق', 'a@b', 'a'.repeat(33)]) expect(aliasProblem(alias)).toBeTruthy()
  // An account without a name answers to its label.
  expect(aliasProblem('team', [{ id: 'x', label: 'Team', alias: '', status: 'active', active: true }])).toContain('already')
})

it('refuses a rename to a name another account has, before asking Hermes', async () => {
  const { list, link, mail } = await setup([account('one', { alias: 'home' }), account('two', { alias: 'work' })])
  expect(await list.renameAccount(mail(), 'one', 'work')).toBe(false)
  expect(list.problemFor('mail')).toBe('Another account is already called “work”.')
  expect(link.sent.some((call) => call.method === 'connectors.accounts.rename')).toBe(false)
})
