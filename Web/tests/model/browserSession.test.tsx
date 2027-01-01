// @vitest-environment jsdom
/** Sign Out at the server's public or tailnet address: this browser's session ends, its private data goes, and the server's gateways stay. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AppInfo, GatewaySummary } from '@shared/api'
import { Screen } from '@/App'
import { SignOutDialog, signOutNoteFor } from '@/features/sidebar/GatewayStatusButton'
import { local } from '@/lib/storage'
import { AppModel, type AppApi } from '@/model/AppModel'
import { atPublicAddress, browserSession, type BrowserSession, finishSignOut, forgetBrowserData, gatewaysFixedHere, type SessionNews, signingOutKey, SignOutFailure } from '@/model/browserSession'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { OfflineCache } from '@/model/offline/OfflineCache'
import { FakeLink, fakeHTTP, fakeSharedStore, TestThread } from './fakes'

vi.hoisted(() => Object.assign(window, { matchMedia: () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }) }))

const work: GatewaySummary = { id: 'work', name: 'Work', address: 'https://hermes.example.com', signedIn: true }
const home: GatewaySummary = { ...work, id: 'home', name: 'Home' }
const info: AppInfo = { build: { version: '1.0', build: 0, commit: 'test' }, demo: false, gateways: [work, home], allowedGateways: [] }
const snapshot = { version: 1 as const, contacts: [], hiddenBots: [], threads: {}, rooms: {}, pictures: {} }

const undo: Array<() => void> = []
let databases = 0
beforeEach(() => window.localStorage.clear())
afterEach(async () => {
  for (const step of undo.splice(0)) step()
  local.bind(null)
  await new Promise((resolve) => setTimeout(resolve))
  vi.unstubAllEnvs()
  vi.unstubAllGlobals()
})

function setUp(session: Partial<BrowserSession> | null = {}, options: { gatewaysFixed?: boolean; info?: AppInfo } = {}) {
  const calls: string[] = []
  const api: AppApi = {
    app: async () => info,
    renameGateway: async () => work,
    signOut: async (id) => void calls.push('shared sign-out ' + id),
    removeGateway: async (id) => void calls.push('shared removal ' + id)
  }
  const cache = new OfflineCache(`session-test-${databases++}`)
  let hear = (_news: SessionNews) => undefined as void
  const fake: BrowserSession = {
    end: async () => void calls.push('end'),
    check: async () => 'same',
    reopen: (where) => void calls.push('reopen ' + where),
    tellOtherTabs: (news) => void calls.push('tell ' + news),
    onNews: (heard) => {
      hear = heard
      return () => void calls.push('unwired')
    },
    // The real one, without closing this test page's storage.
    forget: async (ids, kept) => {
      await forgetBrowserData(ids, kept)
      calls.push('forgot')
    },
    leave: () => void calls.push('leave'),
    ...session
  }
  const app = new AppModel(options.info ?? info, {
    gatewaysFixed: options.gatewaysFixed,
    api,
    cache,
    session: session && fake,
    makeGateway: (summary) => new GatewayModel({ summary, makeLink: () => new FakeLink(summary.id), http: fakeHTTP({}), cache, sharedStore: fakeSharedStore(), makeThread: (context, id, cached) => new TestThread(context, id, cached) })
  })
  undo.push(() => app.stop())
  app.start()
  return { app, calls, cache, hear: (news: SessionNews) => hear(news) }
}

describe('signing out of this browser', () => {
  it('ends the session before anything goes, and never touches the server’s gateways', async () => {
    const { app, calls, cache } = setUp()
    await cache.save('work', snapshot)
    await cache.save('home', snapshot)
    const keep = { appearance: 'dark', 'botPauses.work': JSON.stringify({ paused: {}, holdsHelpers: true }) }
    const gone = { 'drafts.work': '{}', 'drafts.home': '{}', appInfo: '{}', activeGateway: 'work', gatewayAccounts: '{}', somethingNew: 'private' }
    for (const [key, value] of Object.entries({ ...keep, ...gone })) window.localStorage.setItem('usualbot.' + key, value)
    window.localStorage.setItem('another-app', 'its own')
    const model = app.active!

    await app.signOut('home')
    expect(calls).toEqual(['end', 'tell ended', 'forgot', 'leave'])
    expect([app.active, app.gateways, app.signingOut, model.isStarted]).toEqual([null, [], 'done', false])
    expect([await cache.load('work'), await cache.load('home')]).toEqual([null, null])
    expect(Object.keys(window.localStorage).sort()).toEqual(['another-app', 'usualbot.appearance', 'usualbot.botPauses.work'])
  })

  it('leaves everything as it was when you’re still signed in', async () => {
    const { app, calls, cache } = setUp({ end: () => Promise.reject(new SignOutFailure('Still signed in.', false)) })
    await cache.save('work', snapshot)
    window.localStorage.setItem('usualbot.drafts.home', 'typed')
    const model = app.active
    await app.signOut()
    expect(calls).toEqual(['tell kept'])
    expect([app.active, app.signingOut, app.problem, app.gateways.length]).toEqual([model, null, 'Still signed in.', 2])
    expect(await cache.load('work')).not.toBeNull()
    expect(window.localStorage.getItem('usualbot.drafts.home')).toBe('typed')
  })

  it('shows nothing and deletes nothing while the server can’t say, and comes back if you’re still signed in', async () => {
    const answers = [new SignOutFailure('Couldn’t confirm.', true), new SignOutFailure('Couldn’t confirm.', true), new SignOutFailure('Still signed in.', false)]
    const { app, calls, cache } = setUp({ end: () => Promise.reject(answers.shift()!) })
    app.switchTo('home')
    await cache.save('work', snapshot)
    window.localStorage.setItem('usualbot.drafts.work', 'typed')
    await app.signOut()
    const hidden = () => [app.active, app.signingOut, app.askingAgain, app.gateways.length, app.problem]
    expect(hidden()).toEqual([null, 'unsure', false, 2, null])
    // Nothing that opens a gateway by itself brings the chats back.
    app.switchTo('work')
    await app.reload()
    expect(hidden()).toEqual([null, 'unsure', false, 2, null])
    await app.signOut()
    expect(hidden()).toEqual([null, 'unsure', false, 2, null])
    expect(await cache.load('work')).not.toBeNull()
    expect(window.localStorage.getItem('usualbot.drafts.work')).toBe('typed')

    await app.signOut()
    expect([app.active?.id, app.signingOut, app.problem]).toEqual(['home', null, 'Still signed in.'])
    expect(calls).toEqual(['tell unsure', 'tell unsure', 'tell kept'])
  })

  it('finishes on Try Again once the server says it ended', async () => {
    const answers = [() => Promise.reject(new SignOutFailure('Couldn’t confirm.', true)), () => Promise.resolve()]
    const { app, calls, cache } = setUp({ end: () => answers.shift()!() })
    await cache.save('work', snapshot)
    await app.signOut()
    await app.signOut()
    expect(calls).toEqual(['tell unsure', 'tell ended', 'forgot', 'leave'])
    expect(await cache.load('work')).toBeNull()
  })

  it('hides and comes back with another tab', () => {
    const { app, calls, hear } = setUp()
    hear('unsure')
    expect([app.active, app.signingOut]).toEqual([null, 'unsure'])
    hear('kept')
    expect([app.active?.id, app.signingOut, app.problem]).toEqual(['work', null, null])
    expect(calls).toEqual([])
  })

  it('asks once, however often it’s pressed', async () => {
    const { app, calls } = setUp()
    await Promise.all([app.signOut(), app.signOut()])
    expect(calls.filter((call) => call === 'end')).toHaveLength(1)
  })

  it('leaves with another tab, without asking the server again', async () => {
    const { app, calls, hear } = setUp()
    hear('ended')
    await vi.waitFor(() => expect(calls).toContain('leave'))
    expect(calls).toEqual(['forgot', 'leave'])
    expect(app.active).toBeNull()
  })

  it('leaves even when what’s kept can’t be deleted', async () => {
    const { app, calls } = setUp({ forget: () => Promise.reject(new Error('blocked')) })
    await app.signOut().catch(() => undefined)
    expect(calls.at(-1)).toBe('leave')
  })
})

describe('where it applies', () => {
  const here = window.location.origin
  it('is the address the build names, and its tailnet and private local ones', () => {
    // jsdom's page is http://localhost, as the app's own local page is.
    expect([here, atPublicAddress(), browserSession()]).toEqual(['http://localhost:3000', false, null])
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
    expect(browserSession()).toBeNull()
    const publicPin = 'https://iolite.example.org'
    const tailnet = 'https://host.example.ts.net'
    const local = 'http://localhost:9186'
    for (const [pin, origin, own, fixed] of [
      [publicPin, publicPin, true, true],
      [publicPin, tailnet, true, true],
      [publicPin, local, true, true],
      // It may be a tailnet install with nothing in front of it that refuses changes.
      [tailnet, tailnet, true, false],
      [publicPin, 'https://other.example.org', false, false],
      [publicPin, 'https://host.example.ts.net.example.org', false, false],
      [publicPin, 'http://iolite.example.org', false, false],
      [publicPin, 'http://host.example.ts.net', false, false],
      [publicPin, 'http://localhost:9187', false, false],
      [publicPin, 'http://localhost', false, false],
      [publicPin, 'https://localhost:9186', false, false],
      [publicPin, 'http://127.0.0.1:9186', false, false],
      [tailnet, local, false, false],
      ['', local, false, false],
      // No address built in: there's no Hermes sign-in in front of it to end.
      ['', tailnet, false, false],
      ['', publicPin, false, false]
    ] as const) {
      vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pin)
      vi.stubGlobal('window', { location: { origin } })
      expect([browserSession() !== null, gatewaysFixedHere(), atPublicAddress()], `${pin} at ${origin}`).toEqual([own, fixed, pin !== '' && origin === publicPin])
    }
  })

  it('is never the demo’s', () => {
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
    expect(new AppModel({ ...info, demo: true }, { session: {} as BrowserSession }).signsOutBrowser).toBe(false)
  })

  it('still signs the gateway out for everyone elsewhere', async () => {
    const { app, calls } = setUp(null)
    await app.signOut('work')
    expect(calls).toEqual(['shared sign-out work', 'shared removal work'])
    expect(signOutNoteFor(app)).toContain('for every browser')
  })
})

/** The page at its public address, with a server that answers `/auth/logout` and `/api/auth/me`. */
function atPublic(logout: () => Partial<Response> | Error, me: () => Partial<Response> | Error) {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
  const replace = vi.fn()
  const page = Object.create(window, { location: { value: { origin: 'https://iolite.example.org', replace } }, localStorage: { value: window.localStorage } }) as Window
  const fetch = vi.fn(async (path: string, _init?: RequestInit) => {
    const answer = path === '/auth/logout' ? logout() : me()
    if (answer instanceof Error) throw answer
    return answer as Response
  })
  vi.stubGlobal('window', page)
  vi.stubGlobal('fetch', fetch)
  return { session: browserSession()!, fetch, replace }
}
const redirect = { type: 'opaqueredirect' as const, ok: false, status: 0 }
const status = (code: number) => ({ type: 'basic' as const, ok: code < 300, status: code, json: async () => ({ detail: 'Unauthorized' }) })
const person = (id: string) => ({ ...status(200), json: async () => ({ provider: 'basic', user_id: id, email: '' }) })
const marker = () => JSON.parse(window.localStorage.getItem('usualbot.' + signingOutKey) ?? 'null') as unknown
const unsureMarker = { who: '["basic","me"]', ended: false }
/** One answer after another, the last for good. */
const inTurn = (...answers: Array<Partial<Response> | Error>) => () => (answers.length > 1 ? answers.shift()! : answers[0])

describe('asking the server', () => {
  it('posts to this origin with its cookies, and looks that they’re no good any more', async () => {
    const { session, fetch } = atPublic(() => redirect, inTurn(person('me'), status(401)))
    await session.end()
    const me = ['/api/auth/me', 'GET', 'same-origin', 'manual', 'no-store', undefined]
    expect(fetch.mock.calls.map(([path, init]) => [path, init?.method ?? 'GET', init?.credentials, init?.redirect, init?.cache, init?.body])).toEqual([
      me,
      ['/auth/logout', 'POST', 'same-origin', 'manual', 'no-store', undefined],
      me
    ])
    expect(marker()).toEqual({ who: null, ended: true })
  })

  it('takes a session that had already ended', async () => {
    await expect(atPublic(() => redirect, () => status(401)).session.end()).resolves.toBeUndefined()
  })

  it.each([
    ['the session still works', () => redirect, [person('me')], false],
    ['the sign-out was refused', () => status(403), [person('me')], false],
    ['the server fails', () => status(502), [person('me'), status(401)], true],
    ['the answer was lost', () => new TypeError('Failed to fetch'), [person('me'), status(401)], true],
    ['the check can’t be made', () => redirect, [person('me'), new TypeError('Failed to fetch')], true],
    ['the check is redirected', () => redirect, [person('me'), redirect], true]
  ] as const)('doesn’t call it signed out when %s', async (_what, logout, me, unsure) => {
    const failure = await atPublic(logout, inTurn(...me)).session.end().catch((error: unknown) => error)
    expect(failure).toBeInstanceOf(SignOutFailure)
    expect(failure).toMatchObject({ unsure, message: expect.stringContaining(unsure ? 'confirm' : 'still signed in') })
    // One that may have worked is looked into on the next visit.
    expect(marker()).toEqual(unsure ? unsureMarker : null)
  })

  it.each([['offline', new TypeError('Failed to fetch')], ['failing', status(502)], ['not Hermes', { ...status(200), json: async () => Promise.reject(new SyntaxError('<!doctype')) }]] as const)('sends nothing when the server is %s', async (_what, answer) => {
    const { session, fetch } = atPublic(() => redirect, () => answer)
    await expect(session.end()).rejects.toMatchObject({ unsure: false })
    expect(fetch.mock.calls.map(([path]) => path)).toEqual(['/api/auth/me'])
    expect(marker()).toBeNull()
  })

  it('stays unsure when a later try can’t reach the server, and remembers who it was', async () => {
    const { session } = atPublic(() => new TypeError('Failed to fetch'), inTurn(person('me'), status(401), new TypeError('Failed to fetch'), status(401)))
    for (let attempt = 0; attempt < 3; attempt++) {
      await expect(session.end()).rejects.toMatchObject({ unsure: true })
      expect(marker()).toEqual(unsureMarker)
    }
  })

  it('goes to the sign-in page, without asking about unsaved text', () => {
    const { session, replace } = atPublic(() => redirect, () => status(401))
    session.leave()
    expect(replace).toHaveBeenCalledExactlyOnceWith('/login')
  })
})

describe('a page closed while signing out', () => {
  const visit = (left: unknown, me: () => Partial<Response> | Error) => {
    const { fetch } = atPublic(() => redirect, me)
    window.localStorage.setItem('usualbot.drafts.work', 'typed')
    if (left !== null) window.localStorage.setItem('usualbot.' + signingOutKey, JSON.stringify(left))
    return fetch
  }
  const kept = () => Object.keys(window.localStorage)

  it('has nothing to do on any other visit', async () => {
    const fetch = visit(null, () => status(401))
    await finishSignOut()
    expect([kept(), fetch.mock.calls]).toEqual([['usualbot.drafts.work'], []])
  })

  it('finishes one the server had confirmed, without asking again', async () => {
    const fetch = visit({ who: null, ended: true }, () => person('me'))
    await finishSignOut()
    expect([kept(), fetch.mock.calls]).toEqual([[], []])
  })

  it.each([
    ['it ended', unsureMarker, status(401)],
    ['somebody else is signed in', unsureMarker, person('other')],
    ['the server doesn’t say who is signed in', unsureMarker, { ...status(200), json: async () => ({}) }],
    ['nobody knows who it was', { who: null, ended: false }, person('me')],
    ['an older version left it', 1, person('me')]
  ] as const)('deletes what’s kept when %s', async (_what, left, me) => {
    visit(left, () => me)
    await finishSignOut()
    expect(kept()).toEqual([])
  })

  it('keeps it for the same person, still signed in', async () => {
    visit(unsureMarker, () => person('me'))
    await finishSignOut()
    expect(kept()).toEqual(['usualbot.drafts.work'])
  })

  it.each([['offline', new TypeError('Failed to fetch')], ['failing', status(502)]] as const)('opens nothing and deletes nothing while the server is %s', async (_what, answer) => {
    visit(unsureMarker, () => answer)
    await expect(finishSignOut()).rejects.toMatchObject({ status: 0, message: expect.stringContaining('confirm') })
    expect(kept().sort()).toEqual(['usualbot.drafts.work', 'usualbot.' + signingOutKey])
    expect(marker()).toEqual(unsureMarker)
  })

  it('comes back to it when storage hangs', async () => {
    vi.useFakeTimers()
    try {
      const cache = { delete: () => new Promise<void>(() => undefined), keepOnly: async () => undefined } as unknown as OfflineCache
      window.localStorage.setItem('usualbot.' + signingOutKey, '{}')
      window.localStorage.setItem('usualbot.drafts.work', 'typed')
      const done = forgetBrowserData(['work'], cache)
      await vi.advanceTimersByTimeAsync(8_000)
      await done
      expect(Object.keys(window.localStorage)).toEqual(['usualbot.' + signingOutKey])
    } finally {
      vi.useRealTimers()
    }
  })

  it('drops the service worker’s notes, every push registration and what notifications show', async () => {
    const dropped: string[] = []
    const close = vi.fn()
    const registration = (scope: string) => ({ scope, pushManager: { getSubscription: async () => null }, unregister: async () => dropped.push(scope), getNotifications: async () => [{ tag: 't', data: null, close }] })
    vi.stubGlobal('navigator', { userAgent: '', maxTouchPoints: 0, serviceWorker: { getRegistrations: async () => [registration(window.location.origin + '/'), registration(window.location.origin + '/push/old/device/')] } })
    vi.stubGlobal('caches', { open: async () => ({}), delete: async (name: string) => dropped.push(name) })
    Object.defineProperty(window, 'isSecureContext', { value: true, configurable: true })
    await forgetBrowserData([], new OfflineCache(`session-test-${databases++}`))
    expect(dropped.sort()).toEqual([window.location.origin + '/push/old/device/', 'usualbot-share', 'usualbot-state'].sort())
    expect(close).toHaveBeenCalled()
  })
})

describe('the dialog', () => {
  let root: Root
  const show = async (app: AppModel, onOpenChange = vi.fn()) => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    const place = document.body.appendChild(document.createElement('div'))
    root = createRoot(place)
    undo.push(() => {
      act(() => root.unmount())
      place.remove()
    })
    await act(async () => root.render(<SignOutDialog app={app} gatewayId="work" name="Work" open onOpenChange={onOpenChange} />))
    return onOpenChange
  }
  const dialog = () => document.querySelector('[role=alertdialog]')!
  const press = () => act(async () => [...dialog().querySelectorAll('button')].at(-1)!.click())

  it('says what ends and what stays, and waits for the server', async () => {
    let refuse!: (error: Error) => void
    const { app, calls } = setUp({ end: () => new Promise((_resolve, reject) => (refuse = reject)) })
    const onOpenChange = await show(app)
    expect(dialog().textContent).toContain('Sign out of iolite here?')
    expect(dialog().textContent).toContain('Your other devices stay signed in')
    expect(dialog().textContent).not.toContain('every browser')
    // The private addresses take the Hermes sign-in, the public one only a code.
    expect(dialog().textContent).toContain('sign in with Hermes again')
    expect(signOutNoteFor(setUp({}, { gatewaysFixed: true }).app)).toContain('sign in with Hermes again')
    atPublic(() => redirect, () => status(401))
    expect(signOutNoteFor(app)).toContain('new code')
    vi.unstubAllGlobals()
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    await press()
    expect(dialog().textContent).toContain('Signing Out…')
    expect(onOpenChange).not.toHaveBeenCalled()
    await act(async () => refuse(new SignOutFailure('No', false)))
    expect(onOpenChange).toHaveBeenCalledWith(false)
    expect(calls).toEqual(['tell kept'])
  })

  it('keeps the gateway’s own words elsewhere', async () => {
    await show(setUp(null).app)
    expect(dialog().textContent).toContain('Sign out of Work?')
    expect(dialog().textContent).toContain('for every browser that uses it')
  })
})

describe('the page instead of the chats', () => {
  const show = async (app: AppModel) => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    const place = document.body.appendChild(document.createElement('div'))
    const root = createRoot(place)
    undo.push(() => {
      act(() => root.unmount())
      place.remove()
    })
    await act(async () => root.render(<Screen app={app} />))
    return { place, press: (name: string) => act(async () => [...place.querySelectorAll('button')].find((button) => button.textContent === name)!.click()) }
  }

  it('offers only Try Again while it isn’t known whether you’re signed out', async () => {
    const answers = [() => Promise.reject(new SignOutFailure('Couldn’t confirm.', true)), () => Promise.resolve()]
    const { app, calls } = setUp({ end: () => answers.shift()!() })
    await app.signOut()
    const { place, press } = await show(app)
    expect(place.textContent).toContain('nothing has been deleted')
    expect([...place.querySelectorAll('button')].map((button) => button.textContent)).toEqual(['Try Again'])
    await press('Try Again')
    await vi.waitFor(() => expect(calls.at(-1)).toBe('leave'))
  })

  it('never asks for a gateway’s sign-in at the public address', async () => {
    const { app } = setUp({}, { gatewaysFixed: true, info: { ...info, gateways: [{ ...work, signedIn: false }] } })
    const { place } = await show(app)
    expect(place.textContent).toContain('set right on the server')
    expect(place.querySelector('input')).toBeNull()
    expect([...place.querySelectorAll('button')].map((button) => button.textContent)).toEqual(['Try Again', 'Sign Out…'])
  })
})
