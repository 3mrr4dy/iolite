// @vitest-environment jsdom
// @vitest-environment-options {"url":"https://iolite.example.org/"}
/**
 * One browser, one person after another, at an address behind a Hermes sign-in. Each `page()` is a tab
 * of its own: its modules are its own, and storage is shared. The gateway stays the same shared one.
 */
import 'fake-indexeddb/auto'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AppInfo, GatewaySummary } from '@shared/api'
import type { BrowserSession, SessionCheck, SessionNews } from '@/model/browserSession'
import type { OfflineSnapshot } from '@/model/offline/OfflineCache'

vi.hoisted(() => Object.assign(window, { matchMedia: () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }) }))

const work: GatewaySummary = { id: 'work', name: 'Work', address: 'https://hermes.example.com', signedIn: true, provider: 'basic', userId: 'shared' }
const info: AppInfo = { build: { version: '1.0', build: 0, commit: 'test' }, demo: false, gateways: [work], allowedGateways: [] }
const snapshot: OfflineSnapshot = { version: 1, contacts: [], hiddenBots: [], threads: {}, rooms: {}, pictures: {} }
const waiting = { id: 'm1', text: 'send me later', outbox: 'waiting' }
const drafts = JSON.stringify({ texts: { forge: 'private words' }, quotes: {}, outbox: { forge: [waiting] } })

type Who = string | 'out' | 'offline' | 'failing' | 'absent' | 'nobody'
let who: Who
let appAnswers: Array<() => Response>
const asked = vi.fn(async (path: string, _init?: RequestInit) => {
  if (who === 'offline') throw new TypeError('Failed to fetch')
  if (who === 'failing') return new Response('', { status: 502 })
  if (path === '/api/app') return appAnswers.shift()?.() ?? (who === 'out' ? Response.json({ error: 'sign_in', message: 'Sign in.' }, { status: 401 }) : Response.json(info))
  if (who === 'out') return Response.json({ detail: 'Unauthorized' }, { status: 401 })
  if (who === 'absent') return Response.json({ error: 'not_found' }, { status: 404 })
  return Response.json(who === 'nobody' ? {} : { provider: 'basic', user_id: who })
})
const undo: Array<() => void> = []

beforeEach(async () => {
  window.localStorage.clear()
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
  vi.stubGlobal('fetch', asked)
  who = 'ana'
  appAnswers = []
  asked.mockClear()
  const { offline } = await page()
  await offline.offlineCache.keepOnly([])
})
afterEach(() => {
  for (const step of undo.splice(0)) step()
  vi.unstubAllEnvs()
  vi.unstubAllGlobals()
  vi.useRealTimers()
})

async function page() {
  vi.resetModules()
  const session = await import('@/model/browserSession')
  const pwa = await import('@/features/notifications/pwa')
  const offline = await import('@/model/offline/OfflineCache')
  const { api, gatewayFetch } = await import('@/api')
  const { saveToSessionIndex } = await import('@/model/chat/sessionIndex')
  const { DraftSync } = await import('@/model/chat/draftSync')
  const { WorkspaceSync } = await import('@/model/chat/workspaceSync')
  const { local } = await import('@/lib/storage')
  const { Drafts } = await import('@/model/drafts')
  const { startFileStore } = await import('@/features/sessionWorkspace/startFileStore')
  await import('@/features/sessionWorkspace/startFileKeeper')
  /** As `App` does. */
  const open = () => session.finishSignOut().then(() => pwa.loadAppInfo(() => session.readSignedIn(api.app)))
  return { session, offline, local, Drafts, startFileStore, api, gatewayFetch, saveToSessionIndex, DraftSync, WorkspaceSync, open }
}
type Page = Awaited<ReturnType<typeof page>>

/** What the last person left: words, a message waiting to go, a file, and the offline copy. */
async function leaveThings({ local, offline, startFileStore }: Page) {
  local.set('drafts.work', drafts)
  local.setJSON('knownGateways', ['work'])
  await offline.offlineCache.save('work', snapshot)
  expect(await startFileStore.put({ gatewayId: 'work', profile: 'default' }, { id: 'f1', name: 'a.txt', data: new Blob(['x']) })).toBe(true)
}
async function kept({ Drafts, offline, startFileStore }: Page) {
  const mine = new Drafts('work')
  return [mine.text('forge'), mine.outbox('forge').length, (await offline.offlineCache.load('work')) !== null, (await startFileStore.read('work'))?.length]
}
const everything = ['private words', 1, true, 1]
const nothing = ['', 0, false, 0]

describe('after a session ran out', () => {
  async function anaLeft() {
    const first = await page()
    await first.open()
    await leaveThings(first)
    who = 'out'
    const signedOut = await page()
    await expect(signedOut.open()).rejects.toMatchObject({ status: 401, code: 'sign_in' })
    return first
  }

  it('the same person finds everything', async () => {
    await anaLeft()
    who = 'ana'
    const next = await page()
    await next.open()
    expect(await kept(next)).toEqual(everything)
  })

  it.each(['ben', 'nobody'])('finds nothing when it’s %s', async (other) => {
    await anaLeft()
    who = other
    const next = await page()
    expect(await next.open()).toEqual(info)
    expect(await kept(next)).toEqual(nothing)
  })

  it('shows nobody the offline copy before signing in, and deletes nothing', async () => {
    await anaLeft()
    who = 'offline'
    await expect((await page()).open()).rejects.toMatchObject({ code: 'signed_out' })
    who = 'ana'
    const next = await page()
    await next.open()
    expect(await kept(next)).toEqual(everything)
  })

  it('a tab still open can’t write, delete or send once somebody else is in', async () => {
    const old = await anaLeft()
    const typing = new old.Drafts('work')
    who = 'ben'
    const next = await page()
    await next.open()
    next.local.set('drafts.work', '{"texts":{"forge":"ben’s"},"quotes":{}}')
    await next.offline.offlineCache.save('work', snapshot)

    expect(old.local.isStale()).toBe(true)
    typing.setText('forge', 'late words')
    typing.save()
    typing.clear()
    await old.offline.offlineCache.delete('work')
    expect(await old.startFileStore.put({ gatewayId: 'work', profile: 'default' }, { id: 'f2', name: 'b.txt', data: new Blob(['y']) })).toBe(false)
    const clearAppBadge = vi.fn(async () => undefined)
    vi.stubGlobal('navigator', Object.assign(Object.create(navigator), { clearAppBadge }))
    const whose = window.localStorage.getItem('usualbot.owner')
    expect(await old.session.forgetBrowserData(['work'], old.offline.offlineCache)).toBe(false)
    expect([window.localStorage.getItem('usualbot.owner'), old.local.isStale()]).toEqual([whose, true])
    expect(clearAppBadge).not.toHaveBeenCalled()
    asked.mockClear()
    await expect(old.gatewayFetch('work', '/api/x', { method: 'POST' })).rejects.toThrow()
    await expect(old.api.renameGateway('work', 'Mine')).rejects.toThrow()
    await expect(old.saveToSessionIndex('work', 'default', [])).rejects.toThrow()
    // Their opt-in is kept beside the drafts, and the next person may have made the same choice.
    const gateway = { id: 'work', isDemo: false, summary: work, drafts: typing } as never
    next.local.setJSON('draftSync.work', { userId: 'shared', provider: 'basic', epoch: null, deleting: true })
    await new old.DraftSync(gateway).deleteEverywhere()
    next.local.set('draftSync.work', null)
    const labels = new old.WorkspaceSync(gateway, () => [], () => undefined, () => undefined)
    labels.setEnabled(true)
    await labels.refresh()
    expect(asked).not.toHaveBeenCalled()
    expect(await kept(next)).toEqual(['ben’s', 0, true, 0])
  })

  it('a sign-out from a tab of the last person’s doesn’t end the next one’s session', async () => {
    const old = await anaLeft()
    who = 'ben'
    asked.mockClear()
    await expect(old.session.browserSession()!.end()).rejects.toMatchObject({ changed: true })
    expect(asked.mock.calls.map(([path]) => path)).toEqual(['/api/auth/me'])
    await (await page()).open()
    asked.mockClear()
    await expect(old.session.browserSession()!.end()).rejects.toMatchObject({ changed: true })
    expect(asked).not.toHaveBeenCalled()
  })
})

describe('opening', () => {
  it('works offline for the last person, and asks before the first connection', async () => {
    const first = await page()
    await first.open()
    await leaveThings(first)
    who = 'offline'
    const next = await page()
    expect((await next.open()).gateways).toEqual(info.gateways)
    expect(await kept(next)).toEqual(everything)
    const session = next.session.browserSession()!
    expect(await session.check()).toBe('unknown')
    who = 'ben'
    expect(await session.check()).toBe('changed')
  })

  it('asks once for the first connection, then before each', async () => {
    const first = await page()
    await first.open()
    const session = first.session.browserSession()!
    asked.mockClear()
    expect([await session.check(), asked.mock.calls.length]).toEqual(['same', 0])
    who = 'out'
    expect([await session.check(), asked.mock.calls.length]).toEqual(['out', 1])
  })

  it('takes a server that can’t say who it is for one that’s offline', async () => {
    const first = await page()
    await first.open()
    await leaveThings(first)
    who = 'failing'
    await expect((await page()).open()).rejects.toMatchObject({ status: 502 })
    who = 'ana'
    const next = await page()
    await next.open()
    expect(await kept(next)).toEqual(everything)
  })

  it('reads again when only asking who it is renewed the session', async () => {
    appAnswers = [() => Response.json({ error: 'sign_in', message: 'Sign in.' }, { status: 401 })]
    expect(await (await page()).open()).toEqual(info)
  })

  it('keeps what was there from before this was recorded', async () => {
    const first = await page()
    await leaveThings(first)
    const next = await page()
    await next.open()
    expect(await kept(next)).toEqual(everything)
  })

  it('leaves a server without such a sign-in as it was', async () => {
    who = 'absent'
    const first = await page()
    expect(await first.open()).toEqual(info)
    expect([window.localStorage.getItem('usualbot.owner'), await first.session.browserSession()!.check()]).toEqual([null, 'same'])
  })

  it('doesn’t open for somebody else while the last one’s things can’t be deleted', async () => {
    const first = await page()
    await first.open()
    await leaveThings(first)
    who = 'ben'
    const next = await page()
    vi.useFakeTimers({ toFake: ['setTimeout'] })
    next.offline.offlineCache.delete = () => new Promise(() => undefined)
    const opening = next.open().catch((error: unknown) => error)
    await vi.waitFor(() => expect(window.localStorage.getItem('usualbot.owner')).toContain('gone'))
    await vi.advanceTimersByTimeAsync(8_000)
    expect(await opening).toMatchObject({ code: 'storage' })
    vi.useRealTimers()
    const again = await page()
    await again.open()
    expect(await kept(again)).toEqual(nothing)
  })
})

it('a sign-out stops every other tab’s writes before it deletes, also once somebody is signed in again', async () => {
  const first = await page()
  await first.open()
  await leaveThings(first)
  const other = await page()
  await other.open()
  const forgetting = first.session.forgetBrowserData(['work'], first.offline.offlineCache)
  expect(other.local.isStale()).toBe(true)
  other.local.set('drafts.work', drafts)
  await other.offline.offlineCache.save('work', snapshot)
  expect(await forgetting).toBe(true)
  const next = await page()
  await next.open()
  expect(await kept(next)).toEqual(nothing)
  other.local.set('drafts.work', drafts)
  expect(await kept(next)).toEqual(nothing)
})

describe('the app', () => {
  async function appWith(check: () => SessionCheck, gateways = [work]) {
    await page()
    const { AppModel } = await import('@/model/AppModel')
    const { GatewayLink } = await import('@/gateway/link')
    const calls: string[] = []
    let hear = (_news: SessionNews) => undefined as void
    const session: BrowserSession = {
      end: async () => undefined,
      check: async () => check(),
      tellOtherTabs: () => undefined,
      onNews: (heard) => {
        hear = heard
        return () => undefined
      },
      forget: async () => void calls.push('forget'),
      leave: () => void calls.push('leave'),
      reopen: (where) => void calls.push('reopen ' + where)
    }
    const server = { gateways }
    const api = { app: async () => ({ ...info, gateways: server.gateways }), renameGateway: async () => work, signOut: async () => undefined, removeGateway: async () => undefined }
    const sockets: string[] = []
    vi.stubGlobal('WebSocket', class extends EventTarget {
      static OPEN = 1
      static CONNECTING = 0
      readyState = 0
      constructor(url: string) {
        super()
        sockets.push(url)
      }
      close() {}
      send() {}
    })
    const app = new AppModel({ ...info, gateways }, { api, session })
    undo.push(() => app.stop())
    app.start()
    return { app, calls, sockets, server, GatewayLink, hear: (news: SessionNews) => hear(news) }
  }

  it('connects as the person it’s for', async () => {
    const { sockets } = await appWith(() => 'same')
    await vi.waitFor(() => expect(sockets).toHaveLength(1))
  })

  it('opens no socket for somebody else, and starts anew', async () => {
    const { app, calls, sockets } = await appWith(() => 'changed')
    await vi.waitFor(() => expect(calls).toEqual(['reopen start']))
    app.switchTo('work')
    expect([app.active, app.signingOut, sockets]).toEqual([null, 'changed', []])
  })

  it('hides itself when the session ran out, and keeps what you were writing', async () => {
    let now: SessionCheck = 'unknown'
    const { app, calls, sockets } = await appWith(() => now)
    await vi.waitFor(() => expect(app.active?.link?.status).toBe('reconnecting'))
    app.active!.drafts.setText('forge', 'half a thought')
    now = 'out'
    app.active!.reconnect()
    await vi.waitFor(() => expect(app.signingOut).toBe('expired'))
    expect([app.active, sockets, calls]).toEqual([null, [], []])
    expect(window.localStorage.getItem('usualbot.drafts.work')).toContain('half a thought')
    app.signInAgain()
    expect(calls).toEqual(['reopen here'])
  })

  it('goes without deleting when another tab says it’s somebody else’s now', async () => {
    const { calls, hear } = await appWith(() => 'same')
    hear('changed')
    hear('ended')
    expect(calls).toEqual(['reopen start'])
  })

  describe('when the gateway’s own sign-in ends', () => {
    const signedOut: GatewaySummary = { ...work, signedIn: false, provider: undefined, userId: undefined }
    const draft = () => window.localStorage.getItem('usualbot.drafts.work')
    async function ended(first = work) {
      const made = await appWith(() => 'same', [first])
      made.app.active!.drafts.setText('forge', 'half a thought')
      made.server.gateways = [signedOut]
      await made.app.reload()
      expect(made.app.connect?.gatewayId).toBe('work')
      return made
    }

    it('keeps its drafts for the same account, also through a reload', async () => {
      const { app, server } = await ended()
      await app.reload()
      expect(draft()).toContain('half a thought')
      server.gateways = [work]
      await app.reload()
      expect(app.active?.drafts.text('forge')).toBe('half a thought')
    })

    it.each([['another account', { ...work, userId: 'other' }], ['one it doesn’t name', { ...work, userId: '' }]])('deletes them before it opens for %s', async (_what, next) => {
      const { app, server } = await ended()
      server.gateways = [next]
      await app.reload()
      await vi.waitFor(() => expect(app.active?.id).toBe('work'))
      expect([app.active?.drafts.text('forge'), draft()]).toEqual(['', null])
    })

    it('deletes them at once when nobody knows whose they are', async () => {
      await ended({ ...work, userId: '' })
      expect(draft()).toBeNull()
    })

    it('deletes them when somebody signed out of it', async () => {
      const { app, server } = await appWith(() => 'same')
      app.active!.drafts.setText('forge', 'half a thought')
      server.gateways = []
      await app.reload()
      await vi.waitFor(() => expect(draft()).toBeNull())
    })
  })
})
