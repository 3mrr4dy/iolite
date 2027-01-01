/**
 * Signing out of a server behind a Hermes sign-in of its own: at its public or tailnet address, and
 * at the owner's private local one, in a browser or the Mac app.
 * Several devices share one iolite server there, each with a session of its own, so Sign Out ends
 * only this browser's: `POST /auth/logout`, then everything private this browser kept goes. The
 * server's gateways and their sign-ins stay as they are. Anywhere else there's no `BrowserSession`,
 * and Sign Out is the gateway's (`AppModel.signOut`).
 *
 * Nothing kept here is deleted before the server says the session ended. While it can't say, the
 * page shows none of it (`SignOutFailure.unsure`), and a page opened meanwhile asks first.
 */
import { ApiFailure } from '@/api'
import { desktop } from '@/desktop'
import { phoneOrigin, publicOrigin, tailnetOrigin } from '@/lib/phoneOrigin'
import { local, ownerKey } from '@/lib/storage'
import { pausesKey } from '@/model/bots/pauses'
import { GatewayStore } from '@/model/gateway/store'
import { pushRegistrations } from '@/model/notifications/platform'
import { browserShelf, stateCache } from '@/model/notifications/shelf'
import { type OfflineCache, offlineCache } from '@/model/offline/OfflineCache'
import { shareCache } from '@/model/share/shared'

/** Whether the session ended: yes, no, or the server couldn't say. `changed`: somebody else is signed in here now. */
export type SessionNews = 'ended' | 'kept' | 'unsure' | 'changed'

/** Who's signed in, next to who this page is for. `out`: the session ran out, and nobody signed out. */
export type SessionCheck = 'same' | 'out' | 'changed' | 'unknown'

/** Why a sign-out didn't finish, in words. */
export class SignOutFailure extends Error {
  constructor(
    message: string,
    /** The session may have ended, so nothing of it may show until the server says. */
    readonly unsure: boolean,
    readonly changed = false
  ) {
    super(message)
  }
}

export interface BrowserSession {
  /** Ends the session. Throws a `SignOutFailure` unless the server says it has ended. */
  end(): Promise<void>
  /** Has this browser's other tabs do the same: leave, show nothing, or go back to the app. */
  tellOtherTabs(news: SessionNews): void
  /** Asks the server who's signed in here now. */
  check(): Promise<SessionCheck>
  /** What another tab found, or that what's kept here isn't this page's any more. Returns how to stop listening. */
  onNews(heard: (news: SessionNews) => void): () => void
  /** Deletes what this browser kept, for these gateways and any it remembers. */
  forget(gatewayIds: Iterable<string>, cache: OfflineCache): Promise<void>
  /** Leaves for the sign-in page, for good. */
  leave(): void
  /** Opens the app anew, for whoever is signed in: where you were, or its first page for somebody else. */
  reopen(where: 'here' | 'start'): void
}

/** Set from asking to sign out until what this browser kept is gone (`SigningOut`), so a page closed in between still finishes (`finishSignOut`). */
export const signingOutKey = 'signingOut'
const channelName = 'usualbot-session'
/** Storage that hangs (a database another tab holds) can't keep you from leaving. The next visit finishes. */
const forgetLimitMs = 8_000

/** This page is the public address the build names, in a browser. Never on localhost, a tailnet or in the Mac app. */
export function atPublicAddress(): boolean {
  const origin = publicOrigin()
  return !desktop && origin !== null && typeof window !== 'undefined' && window.location.origin === origin
}

/** Where the owner's deployment answers on their own computer, behind the same Hermes sign-in, and the only address the Mac app opens. */
const privateLocalOrigin = 'http://localhost:9186'

/** Any other local page, and a build with no public address, has no such sign-in in front of it. */
const atPrivateLocal = () => publicOrigin() !== null && typeof window !== 'undefined' && window.location.origin === privateLocalOrigin

/**
 * The build names its own address, so it runs behind the Hermes sign-in, and this page is at that
 * address, the owner's tailnet or their private local one. A build that names none has no such
 * sign-in, even on a tailnet.
 */
function atSignInAddress(): boolean {
  if (atPrivateLocal()) return true
  const origin = phoneOrigin()
  if (desktop || origin === null || typeof window === 'undefined') return false
  const here = window.location.origin
  return here === origin || tailnetOrigin(here) !== null
}

/**
 * The proxies of a deployment with a public address refuse changes to its shared gateways, at every
 * address it has. A build that names only a tailnet address may have no proxy, and keeps them.
 */
export const gatewaysFixedHere = (): boolean => publicOrigin() !== null && atSignInAddress()

interface SigningOut {
  /** Who was signed in, or `null` when the server didn't say. */
  who: string | null
  /** The server said the session ended, and only the deleting is left. */
  ended: boolean
}

/** The gateways this browser has kept anything for (`AppModel.forgetSignedOut`). */
export const knownGatewaysKey = 'knownGateways'

const ask = (path: string, init: RequestInit = {}) =>
  fetch(path, { credentials: 'same-origin', cache: 'no-store', redirect: 'manual', ...init, signal: AbortSignal.timeout(15_000) }).catch(() => null)

/** Who this browser is signed in as. `unknown` when the server can't be asked, `absent` when it has no such sign-in. */
async function signedIn(): Promise<{ kind: 'in'; who: string | null } | { kind: 'out' } | { kind: 'unknown'; absent?: boolean }> {
  const answer = await ask('/api/auth/me')
  if (answer?.status === 401) return { kind: 'out' }
  if (answer?.status !== 200) return { kind: 'unknown', absent: answer?.status === 404 }
  const user = (await answer.json().catch(() => null)) as Record<string, unknown> | null
  // Another server's page, or a proxy's, isn't an answer.
  if (!user || typeof user !== 'object') return { kind: 'unknown' }
  const { provider, user_id: id } = user
  return { kind: 'in', who: typeof provider === 'string' && typeof id === 'string' && provider && id ? JSON.stringify([provider, id]) : null }
}

const unsureWords = 'Couldn’t confirm that you’re signed out here. Check your connection and try again.'

const somebodyElse = () => new SignOutFailure('Somebody else is signed in here now.', false, true)

async function end() {
  if (local.isStale()) throw somebodyElse()
  const trying = local.get(signingOutKey) !== null
  const before = await signedIn()
  if (before.kind === 'unknown') {
    throw trying ? new SignOutFailure(unsureWords, true) : new SignOutFailure('Couldn’t reach the server to sign out. You’re still signed in here. Try again.', false)
  }
  // It would sign them out, not you.
  if (before.kind === 'in' && owner && before.who !== owner.who) throw somebodyElse()
  // Before the request: it can end the session and the answer still be lost.
  if (before.kind === 'in' || !trying) local.setJSON(signingOutKey, { who: before.kind === 'in' ? before.who : null, ended: false } satisfies SigningOut)
  const answer = await ask('/auth/logout', { method: 'POST' })
  // It answers with a redirect to the sign-in page, or 401 when there was no session left.
  const taken = answer !== null && (answer.type === 'opaqueredirect' || answer.ok || answer.status === 401)
  const after = await signedIn()
  if (after.kind === 'in') {
    local.set(signingOutKey, null)
    throw new SignOutFailure('Couldn’t sign out. You’re still signed in here. Try again.', false)
  }
  if (!taken || after.kind === 'unknown') throw new SignOutFailure(unsureWords, true)
  local.setJSON(signingOutKey, { who: null, ended: true } satisfies SigningOut)
}

/**
 * Whose things this browser keeps: one person's at a time. Sessions run out, and the next one to sign
 * in at the same address can be somebody else, whose gateways are the same shared ones. `epoch` is
 * new each time what's kept starts over, so a tab from before can tell (`local.isStale`).
 */
interface Owner {
  /** `provider` and `user_id`, or `null` when the server doesn't say. */
  who: string | null
  epoch: string
}

/** Who this page is for, once known. */
let owner: Owner | null = null
/** When the page's opening asked who's signed in, until the first socket makes use of it. */
let askedAt = 0
const freshMs = 10_000
/** The session ran out: what's kept stays for the same person, and isn't shown before they sign in. */
export const expiredKey = 'sessionExpired'

const ownerIn = (raw: string | null): Owner | null => {
  try {
    return raw === null ? null : (JSON.parse(raw) as Owner)
  } catch {
    return { who: null, epoch: '' }
  }
}

function belong(raw: string) {
  owner = ownerIn(raw)
  local.bind(raw)
}

/** One tab at a time, where the browser can: two opened together would each delete what the other starts. */
async function oneTab<T>(run: () => Promise<T>): Promise<T> {
  const locks = typeof navigator === 'undefined' ? undefined : navigator.locks
  if (!locks) return run()
  let started = false
  try {
    return (await locks.request('usualbot-owner', { signal: AbortSignal.timeout(forgetLimitMs + 2_000) }, () => {
      started = true
      return run()
    })) as T
  } catch (error) {
    if (started) throw error
    return run()
  }
}

/** Deletes what's kept before this page shows anything, or shows nothing. */
async function startOver() {
  const done = await forgetBrowserData([])
  owner = null
  local.bind(null)
  if (!done) throw new ApiFailure(500, 'storage', 'Couldn’t delete what was kept here for the last sign-in. Close iolite’s other tabs, then try again.')
}

/** Makes this page `who`'s, once what somebody else left is gone. What nobody is named for is from before this was kept, and stays. */
async function own(who: string | null) {
  let raw = local.get(ownerKey)
  const before = ownerIn(raw)
  if (before && (before.who !== who || !before.epoch)) {
    // A page closed in the middle goes on with it next time.
    local.setJSON(signingOutKey, { who: null, ended: true } satisfies SigningOut)
    await startOver()
    raw = null
  }
  if (raw === null) local.set(ownerKey, (raw = JSON.stringify({ who, epoch: crypto.randomUUID() } satisfies Owner)))
  local.set(expiredKey, null)
  // A browser that refuses storage keeps nothing to guard.
  if (local.get(ownerKey) === raw) belong(raw)
}

async function settleOwner(tries = 3): Promise<'same' | 'out' | 'unknown' | 'absent'> {
  const before = local.get(ownerKey)
  const now = await signedIn()
  const moved = () => tries > 1 && local.get(ownerKey) !== before
  if (moved()) return settleOwner(tries - 1)
  if (now.kind === 'out') {
    local.set(expiredKey, '1')
    return 'out'
  }
  if (now.kind === 'unknown') {
    if (before !== null) belong(before)
    return now.absent && before === null ? 'absent' : 'unknown'
  }
  const settled = await oneTab(async () => {
    if (moved()) return false
    await own(now.who)
    return true
  })
  if (!settled) return settleOwner(tries - 1)
  askedAt = Date.now()
  return 'same'
}

/**
 * What the server says to a page opening (`read`), once what's kept here belongs to whoever is signed
 * in. A server that can't be reached shows the offline copy to the last one signed in, unless their
 * session was known to have run out; nothing is sent before they're asked for (`check`).
 */
export async function readSignedIn<T>(read: () => Promise<T>): Promise<T> {
  if (!atSignInAddress()) return read()
  // Together, so opening takes no longer.
  const reading = read().then(
    (value) => ({ value }),
    (error: unknown) => ({ error })
  )
  const who = await settleOwner()
  const answer = await reading
  const signIn = new ApiFailure(401, 'sign_in', 'Sign in to iolite to continue.')
  if (who === 'out') throw signIn
  if (who === 'unknown' && local.get(expiredKey) !== null) throw new ApiFailure(503, 'signed_out', 'Your sign-in here ended. Connect to the iolite server to sign in again.')
  if ('error' in answer) {
    // Only the question above renews a session that was about to run out (the proxy's own check can't).
    if (who === 'same' && answer.error instanceof ApiFailure && answer.error.status === 401) return read()
    throw answer.error
  }
  if (who === 'unknown') throw new ApiFailure(0, 'offline', 'Can’t check who’s signed in. Check your connection.')
  return answer.value
}

async function check(): Promise<SessionCheck> {
  if (local.isStale()) return 'changed'
  const fresh = owner !== null && Date.now() - askedAt < freshMs
  askedAt = 0
  if (fresh) return 'same'
  const now = await signedIn()
  if (local.isStale()) return 'changed'
  if (now.kind === 'unknown') return now.absent && owner === null ? 'same' : 'unknown'
  if (now.kind === 'out') {
    local.set(expiredKey, '1')
    return 'out'
  }
  if (owner && owner.who !== now.who) return 'changed'
  // Opened offline, before this browser kept whose it was.
  if (!owner) await oneTab(async () => (local.get(ownerKey) === null ? own(now.who) : undefined))
  if (!owner) return local.get(ownerKey) === null ? 'same' : 'changed'
  local.set(expiredKey, null)
  return 'same'
}

/**
 * Deletes everything private this browser kept. Only the theme stays, and the routines paused from
 * here that no gateway has a copy of: without that list nothing would know to turn them back on.
 * Other tabs can't write from the start. Returns whether everything went.
 */
export async function forgetBrowserData(gatewayIds: Iterable<string>, cache: OfflineCache = offlineCache): Promise<boolean> {
  if (local.isStale()) return false
  const gone = JSON.stringify({ gone: crypto.randomUUID() })
  local.set(ownerKey, gone)
  if (local.get(ownerKey) === gone) local.bind(gone)
  const known = local.getJSON<unknown>(knownGatewaysKey, [])
  const ids = [...new Set([...gatewayIds, ...(Array.isArray(known) ? known.filter((id): id is string => typeof id === 'string') : [])])]
  const settle = (work: Array<Promise<unknown>>) => Promise.allSettled(work)
  const work = (async () => {
    // First, as a registration that's gone can't say what it showed.
    for (const notification of await browserShelf.shown()) notification.close()
    await settle(ids.map((id) => GatewayStore.wipe(id, cache)))
    await settle([
      cache.keepOnly([]),
      ...(await pushRegistrations()).map((registration) => registration.unregister()),
      ...(typeof caches === 'undefined' ? [] : [stateCache, shareCache].map((name) => caches.delete(name))),
      navigator.clearAppBadge?.() ?? Promise.resolve()
    ])
    return true
  })().catch(() => false)
  const done = await Promise.race([work, new Promise<false>((resolve) => setTimeout(() => resolve(false), forgetLimitMs))])
  // Another tab took it over, and finishes.
  if (local.isStale()) return false
  local.clear(['appearance', ...ids.map(pausesKey), ...(done ? [] : [signingOutKey, knownGatewaysKey])])
  return done
}

/**
 * Finishes a sign-out the page closed in the middle of, before anything kept is shown. When the
 * server hadn't said that it ended, it's asked now: what's kept stays only for the same person,
 * still signed in. Throws while the server can't be asked, and nothing is shown or deleted.
 */
export async function finishSignOut() {
  if (!atSignInAddress() || local.get(signingOutKey) === null) return
  await oneTab(finish)
}

async function finish() {
  // Another tab may have done it meanwhile.
  if (local.get(signingOutKey) === null) return
  const left = local.getJSON<Partial<SigningOut> | null>(signingOutKey, null)
  if (left?.ended !== true) {
    const now = await signedIn()
    if (now.kind === 'unknown') throw new ApiFailure(0, 'offline', unsureWords)
    if (now.kind === 'in' && now.who !== null && now.who === left?.who) return local.set(signingOutKey, null)
  }
  await startOver()
}

/**
 * The Mac app's window opens only the app's own pages, and would stay here if sent to `/login`. Its
 * first page, loaded anew, finds no session and has the app open `/login` in a sheet (`expired`).
 */
const signInPage = desktop ? '/' : '/login'

function leave() {
  // Back can bring this page back as it was left; and nothing typed here is worth asking about any more.
  window.addEventListener('pageshow', (event) => event.persisted && window.location.replace(signInPage))
  window.addEventListener('beforeunload', (event) => event.stopImmediatePropagation(), { capture: true })
  window.location.replace(signInPage)
}

const session: BrowserSession = {
  end,
  check,
  tellOtherTabs(news) {
    if (typeof BroadcastChannel === 'undefined') return
    const channel = new BroadcastChannel(channelName)
    channel.postMessage(news)
    channel.close()
  },
  onNews(heard) {
    // A tab that slept through a message finds out here, as it's shown again.
    const look = () => {
      const stale = local.isStale()
      if (stale) heard('changed')
      return stale
    }
    window.addEventListener('storage', look)
    window.addEventListener('pageshow', look)
    document.addEventListener('visibilitychange', look)
    const channel = typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel(channelName)
    if (channel) {
      // Late news is about a sign-in this page isn't of.
      channel.onmessage = ({ data }) => !look() && (data === 'ended' || data === 'kept' || data === 'unsure') && heard(data)
    }
    return () => {
      window.removeEventListener('storage', look)
      window.removeEventListener('pageshow', look)
      document.removeEventListener('visibilitychange', look)
      channel?.close()
    }
  },
  async forget(gatewayIds, cache) {
    await forgetBrowserData(gatewayIds, cache)
    local.seal()
  },
  leave,
  reopen(where) {
    window.addEventListener('beforeunload', (event) => event.stopImmediatePropagation(), { capture: true })
    if (where === 'here') window.location.reload()
    else window.location.replace('/')
  }
}

/** This browser's own session, where the server is behind a Hermes sign-in; `null` everywhere else. */
export const browserSession = (): BrowserSession | null => (atSignInAddress() ? session : null)
