import { expect, it, vi } from 'vitest'
import { GatewayHTTPFailure } from '@/gateway/http'
import type { Contact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { parseDeskStatus } from '@/model/whatsapp/deskStatus'
import { deskWords, type DeskConnection, WhatsAppDesk, whatsAppDesk } from '@/model/whatsapp/WhatsAppDesk'
import { answer, plugins } from './fixtures'

function setUp(reply: (path: string) => unknown) {
  const http = vi.fn(async (path: string) => reply(path))
  const connect = (): DeskConnection => ({ id: {}, http: http as DeskConnection['http'] })
  const state = { connection: connect() as DeskConnection | null }
  return { http, connect, state, desk: new WhatsAppDesk(() => state.connection) }
}

it('reads the agreed answer, keeping what couldn’t be read apart from nothing', () => {
  const status = parseDeskStatus(answer())!
  expect(status.outcomes).toMatchObject({ sent: 5, unknown: 3, lastChange: Date.UTC(2026, 11, 31, 9, 58) })
  expect(status.queue).toMatchObject({ total: 4, leaseExpired: 1, fenced: 1 })
  expect(parseDeskStatus(answer({ queue: null, outcomes: null }))).toMatchObject({ queue: null, outcomes: null, worker: 'ready' })
})

it.each([
  ['another version', { version: 2 }],
  ['another window', { window_hours: 1 }],
  ['an unknown worker state', { bridge: 'online' }],
  ['a missing part', { queue: undefined }],
  ['a negative count', { queue: { ...answer().queue, waiting: -2 } }],
  ['parts that don’t add up', { outcomes: { ...answer().outcomes, sent: 6 } }],
  ['more started than there are', { queue: { ...answer().queue, fenced: 5 } }],
  ['a time that isn’t one', { checked_at: 'today' }]
])('refuses %s rather than guess', (_, more) => {
  expect(parseDeskStatus(answer(more))).toBeNull()
})

it('is only for the WhatsApp Bot, one to a gateway', () => {
  const gateway = { onlineLink: null, http: null } as unknown as GatewayModel
  const bot = (id: string, kind = 'agent', profile?: string) => ({ id, kind, details: profile && { profile } }) as unknown as Contact
  expect(whatsAppDesk(gateway, bot('whatsapp'))).toBe(whatsAppDesk(gateway, bot('renamed', 'agent', 'whatsapp')))
  for (const other of [bot('atlas'), bot('whatsapp', 'room'), bot('whatsapp', 'agent', 'atlas'), null]) expect(whatsAppDesk(gateway, other)).toBeNull()
})

it('learns it’s there from the plugin list alone, once a connection', async () => {
  const { desk, http, state, connect } = setUp(() => plugins)
  await Promise.all([desk.check(), desk.check()])
  await desk.check()
  expect(desk.available).toBe(true)
  expect(http.mock.calls).toEqual([['/api/dashboard/plugins?profile=whatsapp']])
  state.connection = connect()
  await desk.check()
  expect(http).toHaveBeenCalledTimes(2)
})

it('isn’t there when the plugin is off or has no API, and unknown when the gateway doesn’t say', async () => {
  const off = setUp(() => [{ name: 'whatsapp-desk', has_api: false }, { name: 'other', has_api: true }])
  await off.desk.check()
  expect(off.desk.available).toBe(false)
  const silent = setUp(() => Promise.reject(new GatewayHTTPFailure(500, '', null)))
  await silent.desk.check()
  expect(silent.desk.available).toBeNull()
})

it('reads the status from its own route and drops it with the connection', async () => {
  const { desk, http, state, connect } = setUp(() => answer())
  await desk.refresh()
  expect(http).toHaveBeenCalledWith('/api/plugins/whatsapp-desk/status?profile=whatsapp')
  expect(desk.status?.worker).toBe('ready')
  state.connection = connect()
  expect(desk.status).toBeNull()
})

it.each(['switch', 'clear'])('ignores an answer that comes after a %s', async (how) => {
  let finish = (_: unknown) => {}
  const { desk, state, connect } = setUp(() => new Promise((resolve) => (finish = resolve)))
  const reading = desk.refresh()
  if (how === 'switch') state.connection = connect()
  else desk.clear()
  finish(answer())
  await reading
  expect(desk).toMatchObject({ status: null, failure: null, loading: false })
})

it.each([
  ['busy', () => ({ ok: false, error: 'busy' }), /Wait a minute/],
  ['busy as an error status', () => Promise.reject(new GatewayHTTPFailure(429, '', { ok: false, error: 'busy' })), /Wait a minute/],
  ['another profile', () => ({ ok: false, error: 'profile_only' }), /own profile/],
  ['unavailable with a 404', () => Promise.reject(new GatewayHTTPFailure(404, '', { ok: false, error: 'unavailable' })), /couldn’t read/],
  ['no plugin', () => Promise.reject(new GatewayHTTPFailure(404, '', { detail: 'Plugin not found' })), deskWords.missing],
  ['a plugin host that failed', () => Promise.reject(new GatewayHTTPFailure(502, '', { detail: 'host' })), deskWords.noAnswer],
  ['a gateway our server can’t reach', () => Promise.reject(new GatewayHTTPFailure(502, 'Can’t reach it.', { error: 'unreachable' })), 'Can’t reach it.'],
  ['something else', () => 'hello', deskWords.unreadable],
  ['null', () => null, deskWords.unreadable]
])('says what to do about %s, without the old numbers', async (_, reply, words) => {
  let next: () => unknown = () => answer()
  const { desk } = setUp(() => next())
  await desk.refresh()
  next = reply
  await desk.refresh()
  expect(desk.status).toBeNull()
  expect(desk.failure).toMatch(words)
})
