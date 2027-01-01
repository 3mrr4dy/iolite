/**
 * Port of HermesKit/Stores/AppModel+Gateways.swift and SavedGateways.swift, with the sign-in side
 * of AppModel.swift (`signOut`, `signInEnded`).
 *
 * The gateways this deployment is signed in to, at most two, and the one in use. As on the Mac, one
 * is in use at a time and the one you leave disconnects fully; this browser keeps its offline copy,
 * drafts and folding for coming back (decisions.md › Gateways). The sign-ins live on our server, so
 * every browser of the deployment sees the same gateways; which one is in use is this browser's.
 */
import { type AppInfo, type GatewaySummary, MAX_GATEWAYS } from '@shared/api'
import { api } from '@/api'
import { describeError } from '@/gateway/errors'
import { GatewayLink } from '@/gateway/link'
import { local } from '@/lib/storage'
import { type BrowserSession, browserSession, gatewaysFixedHere, knownGatewaysKey, type SessionNews, SignOutFailure } from '@/model/browserSession'
import type { AgentAlert } from '@/model/chat/cachedThread'
import type { Contact } from '@/model/contact'
import { Emitter } from '@/model/emitter'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'
import { type OfflineCache, offlineCache } from '@/model/offline/OfflineCache'
import { Observable } from '@/model/observable'

/** The calls to our server the app model makes; tests pass a fake. */
export interface AppApi {
  app(): Promise<AppInfo>
  renameGateway(id: string, name: string): Promise<GatewaySummary>
  signOut(id: string): Promise<void>
  removeGateway(id: string): Promise<void>
}

export interface AppModelOptions {
  api?: AppApi
  cache?: OfflineCache
  /** Makes the model of the gateway in use. The demo and tests pass their own. */
  makeGateway?: (summary: GatewaySummary, app: AppModel) => GatewayModel
  /** The demo's made-up gateways, instead of the server's. */
  gateways?: GatewaySummary[]
  /** This browser's own session, behind a Hermes sign-in. Tests pass their own. */
  session?: BrowserSession | null
  /** The server's gateways can't be changed from this page (`gatewaysFixed`). Tests pass their own. */
  gatewaysFixed?: boolean
}

/** Why the connect screen shows while a gateway is signed in: adding one, or one whose sign-in ended. */
export interface ConnectState {
  /** The gateway asking to be signed in to again, or `null` for Add Gateway. */
  gatewayId: string | null
  /** What happened, in words; `null` when you chose to add a gateway. */
  problem: string | null
}

export interface AppModelEvents {
  /** A Bot or room said something you aren't looking at, on the gateway in use. */
  alert: { gatewayId: string; contact: Contact; alert: AgentAlert }
  alertWithdrawn: { gatewayId: string; id: string }
  /** You've seen a chat, or left a gateway (`contactId: null`): what was said about it can go. */
  alertsCleared: { gatewayId: string; contactId: string | null }
  /** The gateway in use changed; `null` when there's none. */
  activeChanged: GatewayModel | null
  /** A sign-in in this browser added a gateway, now in use: what the Welcome's choice leads to follows (`firstRun.ts`). */
  gatewayAdded: GatewaySummary
}

const activeKey = 'activeGateway'
/** Who each of them was signed in as, for one signed in elsewhere as somebody else. */
const accountsKey = 'gatewayAccounts'

/** `null` when the gateway doesn't say. */
const accountOf = ({ provider, userId }: GatewaySummary) => (provider && userId ? JSON.stringify([provider, userId]) : null)

export class AppModel extends Observable {
  info: AppInfo
  readonly isDemo: boolean
  /** Every gateway the server knows, signed in or not. */
  gateways: GatewaySummary[]
  /** The gateway in use, or `null` while none is (the connect screen). */
  active: GatewayModel | null = null
  /** Where Cancel on the connect screen goes back to: the gateway in use before Add Gateway, or the other one after a sign-in ended. */
  returnGatewayId: string | null = null
  /** Set while the connect screen shows over a signed-in deployment. */
  connect: ConnectState | null = null
  /** Gateways not in use that have notifications waiting (`showNews`). */
  gatewaysWithNews = new Set<string>()
  /** Why the last reload, rename or sign-out failed, in words. Clear it once shown. */
  problem: string | null = null
  /**
   * Signing out of this browser: `asking` the server, then `done` while what was kept here goes and
   * the page leaves. `unsure` while the server can't say whether it ended: nothing is deleted, and
   * nothing shows, until Try Again finds out. `expired` when the session ran out by itself: nothing
   * shows, and everything is kept for the same person. `changed` when somebody else signed in here:
   * the page opens anew for them.
   */
  signingOut: 'asking' | 'unsure' | 'expired' | 'changed' | 'done' | null = null
  /** Try Again is asking, while `unsure`. */
  askingAgain = false
  /**
   * The server's gateways are everyone's, and a deployment with a public address only uses them:
   * its proxies refuse adding, renaming and signing in to one, so nothing here offers them.
   */
  readonly gatewaysFixed: boolean
  readonly events = new Emitter<AppModelEvents>()

  private readonly api: AppApi
  private readonly cache: OfflineCache
  private readonly makeGateway: (summary: GatewaySummary, app: AppModel) => GatewayModel
  /** The demo's made-up gateways, which come back once both are signed out of: the demo never ends. */
  private readonly demoGateways: GatewaySummary[] | null
  private readonly session: BrowserSession | null
  /** The gateway in use before nothing was to show. */
  private hidden: string | null = null
  private unwireSession: (() => void) | null = null
  private unwire: (() => void) | null = null
  /** Gateways whose last account's things are being deleted. None opens before that's done. */
  private readonly clearing = new Map<string, Promise<void>>()
  /** The gateway to open once it is. */
  private wanted: string | null = null

  constructor(info: AppInfo, options: AppModelOptions = {}) {
    super()
    this.info = info
    this.isDemo = info.demo
    this.api = options.api ?? api
    this.cache = options.cache ?? offlineCache
    this.gateways = options.gateways ?? info.gateways
    this.session = info.demo ? null : options.session === undefined ? browserSession() : options.session
    this.gatewaysFixed = !info.demo && (options.gatewaysFixed ?? gatewaysFixedHere())
    this.demoGateways = info.demo ? this.gateways : null
    this.makeGateway = options.makeGateway ?? ((summary) => new GatewayModel({ summary, cache: this.cache, makeLink: (id, gateway) => new GatewayLink(id, gateway, { admit: this.session ? () => this.admit() : undefined }) }))
  }

  /** Reads what the server knows, for a real deployment. The demo is made by `createDemoApp`. */
  static async load(options: AppModelOptions = {}): Promise<AppModel> {
    return new AppModel(await (options.api ?? api).app(), options)
  }

  /** Forgets what this browser kept for gateways signed out elsewhere, then opens the one in use last time. */
  start() {
    this.unwireSession = this.session?.onNews((news) => this.heard(news)) ?? null
    if (this.session) document.addEventListener('visibilitychange', this.shown)
    this.forgetOtherAccounts()
    void this.forgetSignedOut()
    const signedIn = this.signedIn
    const stored = this.isDemo ? null : local.get(activeKey)
    const next = signedIn.find((gateway) => gateway.id === stored) ?? signedIn[0]
    if (next) this.activate(next)
    this.changed()
  }

  /** Leaves the gateway in use, for when the page goes. */
  stop() {
    this.unwireSession?.()
    this.unwireSession = null
    if (this.session) document.removeEventListener('visibilitychange', this.shown)
    this.leave()
  }

  // MARK: - Reading

  /** Sign Out ends this browser's session and nobody else's, whichever gateway is in use (`BrowserSession`). */
  get signsOutBrowser(): boolean {
    return this.session !== null
  }

  /** How to make room for another gateway. Signing out of this browser doesn't. */
  get roomAdvice(): string {
    return this.signsOutBrowser ? 'Sign out of one where iolite runs' : 'Sign out of one'
  }

  get signedIn(): GatewaySummary[] {
    return this.gateways.filter((gateway) => gateway.signedIn)
  }

  get activeGateway(): GatewaySummary | null {
    return this.active ? (this.gateways.find((gateway) => gateway.id === this.active!.id) ?? this.active.summary) : null
  }

  /** The connect screen shows: nothing signed in, Add Gateway, or a sign-in that ended. Never in the demo. */
  get showsConnect(): boolean {
    return !this.isDemo && (this.connect !== null || this.active === null)
  }

  get canAddGateway(): boolean {
    return !this.isDemo && !this.gatewaysFixed && this.connect === null && this.signedIn.length < MAX_GATEWAYS
  }

  /** There are as many gateways as the app takes, and it says so beside Add Gateway. */
  get isFull(): boolean {
    return !this.isDemo && !this.gatewaysFixed && this.signedIn.length >= MAX_GATEWAYS
  }

  /** The gateway's model while it's the one in use. */
  gateway(id: string): GatewayModel | null {
    return this.active?.id === id ? this.active : null
  }

  // MARK: - Switching

  /** Disconnects from the gateway in use and goes to `id`, from its offline copy while it connects. */
  switchTo(id: string) {
    const next = this.signedIn.find((gateway) => gateway.id === id)
    if (!next) return
    if (this.connect === null && this.active?.id === id) return
    this.activate(next)
  }

  /** Leaves the gateway in use for the connect screen, which then offers Cancel to go back. */
  addGateway() {
    if (!this.canAddGateway || !this.active) return
    this.returnGatewayId = this.active.id
    this.leave()
    this.connect = { gatewayId: null, problem: null }
    this.changed()
  }

  /** Back to the gateway you were using before Add Gateway, or the other one after a sign-in ended. */
  cancelAddingGateway() {
    if (this.returnGatewayId) this.switchTo(this.returnGatewayId)
  }

  /**
   * Reads the server's gateways again, after the connect screen signed in or added one. A gateway
   * signed in just now is put in use; one signed out elsewhere is forgotten here.
   */
  async reload() {
    let info: AppInfo
    try {
      info = await this.api.app()
    } catch (error) {
      this.problem = describeError(error)
      this.changed()
      return
    }
    const before = new Set(this.signedIn.map((gateway) => gateway.id))
    this.info = info
    if (!this.isDemo) this.gateways = info.gateways
    this.forgetOtherAccounts()
    void this.forgetSignedOut()
    const active = this.active
    const summary = active ? this.gateways.find((gateway) => gateway.id === active.id) : undefined
    if (active && summary) active.summary = summary
    const added = this.signedIn.find((gateway) => !before.has(gateway.id))
    if (added) {
      this.activate(added)
      this.events.emit('gatewayAdded', added)
    } else if (active && !summary?.signedIn) {
      await this.signInEnded(active.id, 'You were signed out of this gateway, perhaps in another browser. Sign in again.')
      return
    } else if (!this.active && this.wanted === null && this.connect === null && this.signedIn[0]) {
      this.activate(this.signedIn[0])
    }
    this.changed()
  }

  /** The name this deployment shows for a gateway; empty goes back to its address. */
  async rename(id: string, name: string) {
    const trimmed = name.trim()
    const gateway = this.gateways.find((item) => item.id === id)
    if (!gateway || this.gatewaysFixed || gateway.name === trimmed) return
    try {
      const renamed = this.isDemo ? { ...gateway, name: trimmed || new URL(gateway.address).host } : await this.api.renameGateway(id, trimmed)
      this.gateways = this.gateways.map((item) => (item.id === id ? renamed : item))
      if (this.active?.id === id) this.active.summary = renamed
    } catch (error) {
      this.problem = describeError(error)
    }
    this.changed()
  }

  /**
   * Signs out of a gateway (the one in use by default) for every browser of this deployment, and
   * deletes what this browser kept for it; then goes on to the other one, if there is one. As on
   * the Mac, signing out takes the gateway off the list. Where this browser has a session of its
   * own, it's the browser that signs out, and the server's gateways aren't touched.
   */
  async signOut(id = this.active?.id) {
    if (this.session) return this.signOutBrowser(this.session)
    if (!id) return
    this.events.emit('alertsCleared', { gatewayId: id, contactId: null })
    if (this.active?.id === id) {
      const model = this.active
      this.leave()
      await model.forget()
    } else {
      await GatewayStore.wipe(id, this.cache)
    }
    this.forgetAccount(id)
    this.gateways = this.gateways.filter((gateway) => gateway.id !== id)
    if (!this.isDemo) {
      try {
        await this.api.signOut(id)
        await this.api.removeGateway(id)
      } catch (error) {
        this.problem = describeError(error)
      }
    }
    if (this.returnGatewayId === id) this.returnGatewayId = null
    this.connect = null
    if (this.demoGateways && !this.signedIn.length) this.gateways = this.demoGateways
    const next = this.signedIn[0]
    if (next) this.activate(next)
    else if (!this.isDemo) local.set(activeKey, null)
    this.changed()
  }

  /**
   * Nothing kept here goes until the server says the session ended. A sign-out that failed leaves
   * you as you were; one that may have worked shows nothing, and can be tried again.
   */
  private async signOutBrowser(session: BrowserSession) {
    if (this.askingAgain || (this.signingOut !== null && this.signingOut !== 'unsure')) return
    if (this.signingOut === 'unsure') this.askingAgain = true
    else this.signingOut = 'asking'
    this.changed()
    let news: SessionNews = 'ended'
    let problem: string | null = null
    try {
      await session.end()
    } catch (error) {
      news = !(error instanceof SignOutFailure) || error.unsure ? 'unsure' : error.changed ? 'changed' : 'kept'
      problem = error instanceof Error ? error.message : describeError(error)
    }
    this.askingAgain = false
    // Another tab may have left meanwhile, and this one with it.
    if (this.isLeaving) return
    if (news !== 'changed') session.tellOtherTabs(news)
    if (news === 'ended') return this.leaveBrowser()
    if (news === 'kept') this.problem = problem
    this.heard(news)
  }

  private get isLeaving(): boolean {
    return this.signingOut === 'done' || this.signingOut === 'changed'
  }

  /** What signing out came to, here or in another tab. */
  private heard(news: SessionNews) {
    if (this.isLeaving) return
    if (news === 'ended') return void this.leaveBrowser().catch(() => undefined)
    if (news === 'changed') return this.reopenForOther()
    if (news === 'unsure') this.hide('unsure')
    else this.showAgain()
    this.changed()
  }

  /**
   * Before a socket opens: what waits to be sent goes only as the person who wrote it. A session
   * that ran out hides the app and keeps everything; somebody else's opens it anew.
   */
  private async admit(): Promise<'go' | 'wait' | 'stop'> {
    const session = this.session
    if (!session) return 'go'
    const found = await session.check()
    if (this.signingOut !== null && this.signingOut !== 'asking') return 'stop'
    if (found === 'same') return 'go'
    if (found === 'unknown') return 'wait'
    if (found === 'changed') this.reopenForOther()
    else {
      this.hide('expired')
      this.changed()
    }
    return 'stop'
  }

  private lastLook = 0
  /** You may be back after the session ran out, or somebody else is: an open socket wouldn't tell. */
  private shown = () => {
    if (document.visibilityState !== 'visible' || this.signingOut !== null || Date.now() - this.lastLook < 60_000) return
    this.lastLook = Date.now()
    void this.admit()
  }

  /** Nothing of this page is theirs. What it still holds is saved only if it's still its owner's (`local.isStale`). */
  private reopenForOther() {
    if (this.isLeaving) return
    this.signingOut = 'changed'
    for (const { id } of this.gateways) this.events.emit('alertsCleared', { gatewayId: id, contactId: null })
    this.leave()
    this.changed()
    this.session?.reopen('start')
  }

  /** From the page that says the session ran out. */
  signInAgain() {
    this.session?.reopen('here')
  }

  /** The session may have ended: closes the gateway in use, which keeps its offline copy and drafts as when you switch. */
  private hide(why: 'unsure' | 'expired') {
    const wasHidden = this.signingOut === 'unsure' || this.signingOut === 'expired'
    this.signingOut = why
    if (wasHidden) return
    this.hidden = this.active?.id ?? null
    for (const { id } of this.gateways) this.events.emit('alertsCleared', { gatewayId: id, contactId: null })
    this.leave()
  }

  /** You're still signed in: the gateway that was in use comes back from its offline copy. */
  private showAgain() {
    const wasHidden = this.signingOut === 'unsure' || this.signingOut === 'expired'
    this.signingOut = null
    if (!wasHidden || this.connect !== null) return
    const next = this.signedIn.find((gateway) => gateway.id === this.hidden) ?? this.signedIn[0]
    this.hidden = null
    if (next) this.activate(next)
  }

  /** The session has ended, here or in another tab: nothing of it stays on screen or in this browser. */
  private async leaveBrowser() {
    const session = this.session
    if (!session || this.signingOut === 'done') return
    this.signingOut = 'done'
    const ids = this.gateways.map((gateway) => gateway.id)
    for (const gatewayId of ids) this.events.emit('alertsCleared', { gatewayId, contactId: null })
    const model = this.active
    this.leave()
    this.connect = null
    this.gateways = []
    this.changed()
    try {
      // It stops writing at once. Its copies go with the rest, which doesn't wait for storage forever.
      void model?.forget().catch(() => undefined)
      await session.forget(ids, this.cache)
    } finally {
      session.leave()
    }
  }

  /** Marks gateways not in use as having notifications waiting; the demo shows its own. */
  showNews(ids: Iterable<string>) {
    const news = new Set([...ids].filter((id) => id !== this.active?.id))
    if (news.size === this.gatewaysWithNews.size && [...news].every((id) => this.gatewaysWithNews.has(id))) return
    this.gatewaysWithNews = news
    this.changed()
  }

  clearProblem() {
    if (this.problem === null) return
    this.problem = null
    this.changed()
  }

  // MARK: - Internals

  private activate(summary: GatewaySummary) {
    // A link, a notification or a reload can't bring the app back.
    if (this.signingOut !== null && this.signingOut !== 'asking') return
    this.connect = null
    this.returnGatewayId = null
    if (this.active?.id === summary.id) return this.changed()
    this.leave()
    const clearing = this.clearing.get(summary.id)
    if (clearing) {
      this.wanted = summary.id
      void clearing.then(() => {
        const now = this.signedIn.find((gateway) => gateway.id === summary.id)
        if (this.wanted === summary.id && now) this.activate(now)
      })
      return this.changed()
    }
    if (!this.isDemo) local.set(activeKey, summary.id)
    const model = this.makeGateway(summary, this)
    this.active = model
    if (this.gatewaysWithNews.delete(summary.id)) this.gatewaysWithNews = new Set(this.gatewaysWithNews)
    this.unwire = this.wire(model)
    void model.start()
    this.events.emit('activeChanged', model)
    this.changed()
  }

  private wire(model: GatewayModel): () => void {
    const gatewayId = model.id
    const offs = [
      model.events.on('alert', ({ contact, alert }) => this.events.emit('alert', { gatewayId, contact, alert })),
      model.events.on('alertWithdrawn', (id) => this.events.emit('alertWithdrawn', { gatewayId, id })),
      model.events.on('alertsCleared', (contactId) => this.events.emit('alertsCleared', { gatewayId, contactId })),
      model.events.on('signInEnded', (problem) => void this.signInEnded(gatewayId, problem))
    ]
    return () => offs.forEach((off) => off())
  }

  /** Lets go of the gateway in use; its model saves what this browser keeps. */
  private leave() {
    this.wanted = null
    const model = this.active
    if (!model) return
    this.active = null
    this.unwire?.()
    this.unwire = null
    model.stop()
    this.events.emit('activeChanged', null)
  }

  /**
   * The gateway wants you to sign in again: the connect screen asks, with Cancel going to the other
   * gateway if there is one. Our server keeps the gateway, signed out, so signing in again is one
   * step. What this browser kept for it stays for the same account (`forgetOtherAccounts`), and goes
   * when the gateway never said whose it is, or was taken off the list: somebody signed out.
   */
  private async signInEnded(id: string, problem: string) {
    const other = this.signedIn.find((gateway) => gateway.id !== id)
    const keeps = this.gateways.some((gateway) => gateway.id === id) && this.knownAccount(id) !== null
    this.events.emit('alertsCleared', { gatewayId: id, contactId: null })
    if (keeps) {
      if (this.active?.id === id) this.leave()
      void GatewayStore.lock(id)
    } else if (this.active?.id === id) {
      const model = this.active
      this.leave()
      await model.forget()
    } else {
      await GatewayStore.wipe(id, this.cache)
    }
    if (!keeps) this.forgetAccount(id)
    this.gateways = this.gateways.map((gateway) => (gateway.id === id ? { ...gateway, signedIn: false } : gateway))
    this.returnGatewayId = other?.id ?? null
    this.connect = { gatewayId: id, problem }
    this.changed()
  }

  /** Who the gateway was last signed in as, when it said. */
  private knownAccount(id: string): string | null {
    const account = local.getJSON<Record<string, unknown> | null>(accountsKey, null)?.[id]
    return typeof account === 'string' ? account : null
  }

  /** Signed out here, with nothing of the account left: whoever signs in next has nothing to clear. */
  private forgetAccount(id: string) {
    const { [id]: _gone, ...others } = local.getJSON<Record<string, unknown> | null>(accountsKey, null) ?? {}
    local.setJSON(accountsKey, Object.keys(others).length ? others : undefined)
  }

  /**
   * Deletes what this browser kept for a gateway that's signed in as somebody else by now, which
   * another browser of this deployment can do: their drafts, files and chats aren't this account's.
   * Nor can they be told to be, when it named the last account and doesn't name this one.
   */
  private forgetOtherAccounts() {
    if (this.isDemo) return
    const known = local.getJSON<Record<string, unknown> | null>(accountsKey, null) ?? {}
    const accounts: Record<string, unknown> = {}
    // One whose sign-in ended is still somebody's.
    for (const { id, signedIn } of this.gateways) if (!signedIn && typeof known[id] === 'string') accounts[id] = known[id]
    for (const gateway of this.signedIn) {
      const { id } = gateway
      const account = accountOf(gateway)
      accounts[id] = known[id] ?? account
      if (accounts[id] === account || this.clearing.has(id)) continue
      this.events.emit('alertsCleared', { gatewayId: id, contactId: null })
      const open = this.active?.id === id ? this.active : null
      if (open) this.leave()
      const cleared = (open ? open.forget() : GatewayStore.wipe(id, this.cache)).then(() => {
        this.clearing.delete(id)
        // Only now: a page closed before this starts over next time.
        local.setJSON(accountsKey, { ...local.getJSON<Record<string, unknown>>(accountsKey, {}), [id]: account })
      })
      this.clearing.set(id, cleared)
      if (open) this.activate(gateway)
    }
    local.setJSON(accountsKey, Object.keys(accounts).length ? accounts : undefined)
  }

  /** Deletes what this browser kept for gateways signed out of, here or in another browser. */
  private async forgetSignedOut() {
    if (this.isDemo) return
    // One that's listed with its sign-in ended keeps its things while it's known whose they are.
    const signedIn = this.gateways.filter((gateway) => gateway.signedIn || this.knownAccount(gateway.id) !== null).map((gateway) => gateway.id)
    const known = local.getJSON<unknown>(knownGatewaysKey, [])
    for (const id of Array.isArray(known) ? known : []) {
      if (typeof id === 'string' && !signedIn.includes(id)) await GatewayStore.wipe(id, this.cache)
    }
    local.setJSON(knownGatewaysKey, signedIn)
    await this.cache.keepOnly(signedIn)
  }
}
