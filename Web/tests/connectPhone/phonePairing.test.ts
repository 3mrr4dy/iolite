/** The life of a pairing code: asked for once, watched, and taken back (src/model/pairing). */
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { pairingAPI, PairingFailure, type PairingAPI } from '@/model/pairing/pairingAPI'
import { PhonePairing } from '@/model/pairing/phonePairing'

const origin = 'https://bot.example.ts.net'
const code = 'Ab_-'.repeat(10) + 'xyz'
const other = 'Z'.repeat(43)
const answer = (value = code) => ({ code: value, expires_in: 120, origin })
const pending = { status: 'pending' }

let issue: ReturnType<typeof vi.fn<PairingAPI['issue']>>
let status: ReturnType<typeof vi.fn<PairingAPI['status']>>
let cancel: ReturnType<typeof vi.fn<PairingAPI['cancel']>>
const make = (configured: string | null = null) => new PhonePairing({ issue, status, cancel }, configured)
const settle = () => vi.advanceTimersByTimeAsync(0)
const opened = async (configured: string | null = null) => {
  const pairing = make(configured)
  pairing.start()
  await settle()
  return pairing
}

beforeEach(() => {
  vi.useFakeTimers()
  issue = vi.fn(async () => answer())
  status = vi.fn(async () => pending)
  cancel = vi.fn(async () => undefined)
})
afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

it('asks for nothing until it opens, then once, and shows the whole link', async () => {
  const pairing = make()
  await vi.advanceTimersByTimeAsync(10_000)
  expect(issue).not.toHaveBeenCalled()
  // React's development double: open, close, open.
  pairing.start()
  pairing.close()
  pairing.start()
  await settle()
  expect(issue).toHaveBeenCalledTimes(1)
  expect(pairing.state).toEqual({ kind: 'ready', link: `${origin}/#iolite-pair=${code}`, secondsLeft: 120 })
})

it('says when a phone has signed in, then stops asking', async () => {
  const pairing = await opened()
  await vi.advanceTimersByTimeAsync(2000)
  expect(status).toHaveBeenLastCalledWith(code, expect.any(AbortSignal))
  status.mockResolvedValue({ status: 'paired' })
  await vi.advanceTimersByTimeAsync(2000)
  expect(pairing.state).toEqual({ kind: 'paired' })
  const asked = status.mock.calls.length
  await vi.advanceTimersByTimeAsync(130_000)
  pairing.close()
  expect(status).toHaveBeenCalledTimes(asked)
  // A used code has nothing to cancel, and the result stays while the dialog fades.
  expect(cancel).not.toHaveBeenCalled()
  expect(pairing.state).toEqual({ kind: 'paired' })
})

it('counts down, drops the code when its time is up, and never makes another by itself', async () => {
  const pairing = await opened()
  await vi.advanceTimersByTimeAsync(20_000)
  expect(pairing.state).toMatchObject({ secondsLeft: 100 })
  await vi.advanceTimersByTimeAsync(100_000)
  expect(pairing.state).toEqual({ kind: 'expired' })
  await vi.advanceTimersByTimeAsync(300_000)
  expect(issue).toHaveBeenCalledTimes(1)
})

it('notices a phone that used the code in its last moment', async () => {
  const pairing = await opened()
  await vi.advanceTimersByTimeAsync(119_000)
  status.mockResolvedValue({ status: 'paired' })
  await vi.advanceTimersByTimeAsync(1000)
  expect(pairing.state).toEqual({ kind: 'paired' })
})

it('takes the code back on closing and on asking for a new one', async () => {
  const pairing = await opened()
  issue.mockResolvedValue(answer(other))
  pairing.start()
  await settle()
  expect(cancel.mock.calls).toEqual([[code]])
  pairing.close()
  expect(cancel.mock.calls).toEqual([[code], [other]])
  expect(JSON.stringify(pairing.state)).not.toContain(other)
  await vi.advanceTimersByTimeAsync(10_000)
  expect(status).not.toHaveBeenCalled()
})

it('takes back a code that arrives after closing, without showing it', async () => {
  let arrive: (value: unknown) => void = () => undefined
  issue.mockReturnValue(new Promise((resolve) => (arrive = resolve)))
  const pairing = await opened()
  pairing.close()
  arrive(answer())
  await settle()
  expect(cancel.mock.calls).toEqual([[code]])
  expect(pairing.state).toEqual({ kind: 'closed' })
})

it('doesn’t ask while the page is hidden, and asks at once when it’s back', async () => {
  const pairing = await opened()
  pairing.setVisible(false)
  await vi.advanceTimersByTimeAsync(30_000)
  expect(status).not.toHaveBeenCalled()
  pairing.setVisible(true)
  expect(status).toHaveBeenCalledTimes(1)
})

it.each([
  ['another site', { ...answer(), origin: 'https://bot.example.com' }, 'address'],
  ['a path', { ...answer(), origin: origin + '/login' }, 'address'],
  ['capitals', { ...answer(), origin: 'https://Bot.example.ts.net' }, 'address'],
  ['a host that isn’t the configured one', { ...answer(), origin: 'https://other.example.ts.net' }, 'address'],
  ['no lifetime', { ...answer(), expires_in: '120' }, 'server'],
  ['an endless lifetime', { ...answer(), expires_in: 86_400 }, 'server']
])('shows no code for an answer with %s, and takes it back', async (_, value, problem) => {
  issue.mockResolvedValue(value)
  const pairing = await opened(origin)
  expect(pairing.state).toEqual({ kind: 'problem', problem })
  expect(cancel.mock.calls).toEqual([[code]])
})

it.each(['short', code + '=', code.slice(1) + '/', code + '\n', null])('refuses a code of the wrong shape: %j', async (value) => {
  issue.mockResolvedValue({ ...answer(), code: value })
  const pairing = await opened()
  expect(pairing.state).toEqual({ kind: 'problem', problem: 'server' })
  expect(cancel).not.toHaveBeenCalled()
})

it('keeps the code through a dropped status answer, but not through an ended sign-in', async () => {
  const pairing = await opened()
  status.mockRejectedValueOnce(new PairingFailure('offline')).mockRejectedValueOnce(new PairingFailure('signIn'))
  await vi.advanceTimersByTimeAsync(2000)
  expect(pairing.state.kind).toBe('ready')
  await vi.advanceTimersByTimeAsync(5000)
  expect(pairing.state).toEqual({ kind: 'problem', problem: 'signIn' })
})

it('sends every call to this origin alone, with the code only in the body', async () => {
  const fetch = vi.fn(async (_url: string, _init: RequestInit) => Response.json(pending))
  vi.stubGlobal('fetch', fetch)
  await pairingAPI.issue('phone')
  await pairingAPI.status(code, new AbortController().signal)
  await pairingAPI.cancel(code)
  expect(fetch.mock.calls.map(([url, init]) => [url, init.body])).toEqual([
    ['/api/iolite/pairings', '{}'],
    ['/api/iolite/pairings/status', JSON.stringify({ code })],
    ['/api/iolite/pairings/cancel', JSON.stringify({ code })]
  ])
  for (const [, init] of fetch.mock.calls) {
    expect(init).toMatchObject({ method: 'POST', redirect: 'error', credentials: 'same-origin', cache: 'no-store', headers: { 'content-type': 'application/json' } })
  }
})

it.each([[404, 'older'], [405, 'older'], [501, 'older'], [401, 'signIn'], [403, 'refused'], [429, 'busy'], [500, 'server'], [502, 'server']])('reads a %i as “%s”, without the answer’s words', async (httpStatus, problem) => {
  vi.stubGlobal('fetch', async () => new Response(`no: ${code}`, { status: httpStatus }))
  const error = await pairingAPI.status(code, new AbortController().signal).catch((caught: unknown) => caught)
  expect(error).toMatchObject({ problem })
  expect(String(error)).not.toContain(code)
})

it('never quotes an answer that isn’t JSON, and calls a failed request offline', async () => {
  vi.stubGlobal('fetch', async () => new Response(code))
  const error = await pairingAPI.issue('phone').catch((caught: unknown) => caught)
  expect(error).toMatchObject({ problem: 'server' })
  expect(String((error as Error).stack)).not.toContain(code)
  vi.stubGlobal('fetch', async () => Promise.reject(new TypeError('Failed to fetch')))
  await expect(pairingAPI.issue('phone')).rejects.toMatchObject({ problem: 'offline' })
})

const pinned = 'https://iolite.example.org'
const typed = 'ABCD2345WXYZ'
const typedAnswer = { code: typed, expires_in: 120, origin: pinned }

it('asks for a computer’s code by its kind, and nothing else', async () => {
  const fetch = vi.fn(async (_url: string, _init: RequestInit) => Response.json(typedAnswer))
  vi.stubGlobal('fetch', fetch)
  await pairingAPI.issue('browser')
  expect(fetch.mock.calls.map(([url, init]) => [url, init.body])).toEqual([['/api/iolite/pairings', '{"kind":"browser"}']])
})

it('takes the other kind’s code back before asking for the new one, both ways', async () => {
  let cancelled: () => void = () => undefined
  cancel.mockImplementation(() => new Promise((resolve) => (cancelled = () => resolve(undefined))))
  issue.mockImplementation(async (kind) => (kind === 'browser' ? typedAnswer : { ...answer(), origin: pinned }))
  const pairing = await opened(pinned)
  for (const [kind, before] of [['browser', code], ['phone', typed]] as const) {
    const asked = issue.mock.calls.length
    pairing.close()
    pairing.start(kind)
    await settle()
    expect(cancel).toHaveBeenLastCalledWith(before)
    expect(issue).toHaveBeenCalledTimes(asked)
    expect(pairing.state).toEqual({ kind: 'starting' })
    cancelled()
    await settle()
    expect(issue).toHaveBeenLastCalledWith(kind)
    expect(pairing.state.kind).toBe('ready')
  }
  expect(cancel).toHaveBeenCalledTimes(2)
})

it('doesn’t wait forever for a stuck cancel, or ask after closing meanwhile', async () => {
  cancel.mockReturnValue(new Promise(() => undefined))
  const pairing = await opened(origin)
  pairing.start('browser')
  await vi.advanceTimersByTimeAsync(3000)
  expect(issue).toHaveBeenCalledTimes(2)
  pairing.start('phone')
  pairing.close()
  await vi.advanceTimersByTimeAsync(3000)
  expect(issue).toHaveBeenCalledTimes(2)
})

it('shows a typed code with its address, watches it, and never puts it in a link', async () => {
  issue.mockResolvedValue(typedAnswer)
  const pairing = make(pinned)
  pairing.start('browser')
  await settle()
  expect(pairing.state).toEqual({ kind: 'ready', typed, origin: pinned, secondsLeft: 120 })
  status.mockResolvedValue({ status: 'paired' })
  await vi.advanceTimersByTimeAsync(2000)
  expect(status).toHaveBeenLastCalledWith(typed, expect.any(AbortSignal))
  expect(pairing.state).toEqual({ kind: 'paired' })
})

it('takes back the phone code an older server makes instead, shown or late', async () => {
  const pairing = make(origin)
  pairing.start('browser')
  await settle()
  expect(pairing.state).toEqual({ kind: 'problem', problem: 'older' })
  pairing.start()
  await Promise.resolve()
  pairing.close()
  await settle()
  expect(cancel.mock.calls).toEqual([[code], [code]])
})

it.each(['abcd2345wxyz', 'ABCD-2345-WX', 'ABCD2345WXY', typed + '\n'])('refuses a typed code of the wrong shape: %j', async (value) => {
  issue.mockResolvedValue({ ...typedAnswer, code: value })
  const pairing = make(pinned)
  pairing.start('browser')
  await settle()
  expect(pairing.state).toEqual({ kind: 'problem', problem: 'server' })
})

it.each([
  ['a public address no build names', null, pinned],
  ['a public address in a private build', origin, pinned],
  ['another public address', pinned, 'https://iolite.example.com'],
  ['a tailnet address in a public build', pinned, origin],
  ['no address', pinned, undefined],
  ['no address, with none built in', null, undefined]
])('trusts no code for %s', async (_, configured, named) => {
  issue.mockResolvedValue({ ...answer(), origin: named })
  const pairing = await opened(configured)
  expect(pairing.state).toEqual({ kind: 'problem', problem: 'address' })
  expect(cancel.mock.calls).toEqual([[code]])
})
