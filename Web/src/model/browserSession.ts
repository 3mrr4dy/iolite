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
import { local } from '@/lib/storage'
import { pausesKey } from '@/model/bots/pauses'
import { GatewayStore } from '@/model/gateway/store'
import { pushRegistrations } from '@/model/notifications/platform'
import { browserShelf, stateCache } from '@/model/notifications/shelf'
import { type OfflineCache, offlineCache } from '@/model/offline/OfflineCache'
import { shareCache } from '@/model/share/shared'

/** Whether the session ended: yes, no, or the server couldn't say. */
export type SessionNews = 'ended' | 'kept' | 'unsure'

/** Why a sign-out didn't finish, in words. */
export class SignOutFailure extends Error {
  constructor(
    message: string,
    /** The session may have ended, so nothing of it may show until the server says. */
    readonly unsure: boolean
  ) {
    super(message)
  }
}

export interface BrowserSession {
  /** Ends the session. Throws a `SignOutFailure` unless the server says it has ended. */
  end(): Promise<void>
  /** Has this browser's other tabs do the same: leave, show nothing, or go back to the app. */
  tellOtherTabs(news: SessionNews): void
  /** What another tab found. Returns how to stop listening. */
  onNews(heard: (news: SessionNews) => void): () => void
  /** Deletes what this browser kept, for these gateways and any it remembers. */
  forget(gatewayIds: Iterable<string>, cache: OfflineCache): Promise<void>
  /** Leaves for the sign-in page, for good. */
  leave(): void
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

/** Who this browser is signed in as. `unknown` when the server can't be asked. */
async function signedIn(): Promise<{ kind: 'in'; who: string | null } | { kind: 'out' } | { kind: 'unknown' }> {
  const answer = await ask('/api/auth/me')
  if (answer?.status === 401) return { kind: 'out' }
  if (answer?.status !== 200) return { kind: 'unknown' }
  const user = (await answer.json().catch(() => null)) as Record<string, unknown> | null
  // Another server's page, or a proxy's, isn't an answer.
  if (!user || typeof user !== 'object') return { kind: 'unknown' }
  const { provider, user_id: id } = user
  return { kind: 'in', who: typeof provider === 'string' && typeof id === 'string' && provider && id ? JSON.stringify([provider, id]) : null }
}

const unsureWords = 'Couldn’t confirm that you’re signed out here. Check your connection and try again.'

async function end() {
  const trying = local.get(signingOutKey) !== null
  const before = await signedIn()
  if (before.kind === 'unknown') {
    throw trying ? new SignOutFailure(unsureWords, true) : new SignOutFailure('Couldn’t reach the server to sign out. You’re still signed in here. Try again.', false)
  }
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
 * Deletes everything private this browser kept. Only the theme stays, and the routines paused from
 * here that no gateway has a copy of: without that list nothing would know to turn them back on.
 */
export async function forgetBrowserData(gatewayIds: Iterable<string>, cache: OfflineCache = offlineCache) {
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
  local.clear(['appearance', ...ids.map(pausesKey), ...(done ? [] : [signingOutKey, knownGatewaysKey])])
}

/**
 * Finishes a sign-out the page closed in the middle of, before anything kept is shown. When the
 * server hadn't said that it ended, it's asked now: what's kept stays only for the same person,
 * still signed in. Throws while the server can't be asked, and nothing is shown or deleted.
 */
export async function finishSignOut() {
  if (!atSignInAddress() || local.get(signingOutKey) === null) return
  const left = local.getJSON<Partial<SigningOut> | null>(signingOutKey, null)
  if (left?.ended !== true) {
    const now = await signedIn()
    if (now.kind === 'unknown') throw new ApiFailure(0, 'offline', unsureWords)
    if (now.kind === 'in' && now.who !== null && now.who === left?.who) return local.set(signingOutKey, null)
  }
  await forgetBrowserData([])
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
  tellOtherTabs(news) {
    if (typeof BroadcastChannel === 'undefined') return
    const channel = new BroadcastChannel(channelName)
    channel.postMessage(news)
    channel.close()
  },
  onNews(heard) {
    if (typeof BroadcastChannel === 'undefined') return () => undefined
    const channel = new BroadcastChannel(channelName)
    channel.onmessage = ({ data }) => (data === 'ended' || data === 'kept' || data === 'unsure') && heard(data)
    return () => channel.close()
  },
  async forget(gatewayIds, cache) {
    await forgetBrowserData(gatewayIds, cache)
    local.seal()
  },
  leave
}

/** This browser's own session, where the server is behind a Hermes sign-in; `null` everywhere else. */
export const browserSession = (): BrowserSession | null => (atSignInAddress() ? session : null)
