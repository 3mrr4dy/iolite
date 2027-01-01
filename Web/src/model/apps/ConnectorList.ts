/**
 * Port of HermesKit/Apps/ConnectorList.swift.
 *
 * The apps a Bot can connect through the Nous Portal (Hermes's hosted connectors, such as Gmail or
 * Slack), apart from its MCP servers. The accounts belong to the Nous Portal sign-in of the Bot's
 * profile, and the Bot uses them through Hermes's own tools. Everything goes through the socket's
 * `connectors.*` methods with an account owner.
 */
import { type ConnectionTarget, describeConnectorError, parseTarget, rpcCode } from '@/model/apps/connectionTarget'
import { aliasProblem, connectParams, describeAccountError, firstAccount, signedInAccount, signInKey, type SignInTarget, signInTargetOf } from '@/model/apps/connectorSignIn'
import { byConnector, type Connector, mergeConnectors, parseConnectorTools, type ConnectorAccount, type ConnectorCatalog } from './connectorInventory'
export { mergeConnectors } from './connectorInventory'
export type { Connector, ConnectorAccount, ConnectorCatalog, ConnectorTool } from './connectorInventory'
import { Observable } from '@/model/observable'
import type { RPCSource } from '@/model/profile/http'
import { jsonRpcErrorReason } from '@vendor/hermes/json-rpc-channel'
import { isObject, str } from '@/model/routines/routine'

/** `unavailable`: this gateway or profile has no hosted connectors (no Nous Portal account). */
export type ConnectorPhase = 'loading' | 'ready' | 'unavailable' | 'failed'

/** A connect under way (`waiting`: the vendor's page is open; Hermes reports when you're done; `checking`: it reported, and its account list has to agree), or why the last one didn't finish. */
export type Connecting = { kind: 'starting' } | { kind: 'waiting' } | { kind: 'checking' } | { kind: 'failed'; message: string }

interface Attempt {
  connector: Connector
  target: SignInTarget
  key: string
  /** The app's accounts before it started. */
  before: ConnectorAccount[]
  /** The account Hermes last said it's for. An operation is often gone by the time it has finished. */
  connectionId?: string
  open: (url: string | null) => void
}

const notInTime = 'The sign-in wasn’t finished in time. Try again.'
const notUnderstood = 'The gateway sent a response iolite doesn’t understand.'
const owner = { type: 'account' }
const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

export class ConnectorList extends Observable {
  readonly profile: string
  phase: ConnectorPhase = 'loading'
  failure: string | null = null
  connectors: Connector[] = []
  /** Sign-ins under way by `signInKey`, so accounts of one app don't share one. */
  connecting = new Map<string, Connecting>()
  disconnecting = new Set<string>()
  notice: string | null = null
  problem: string | null = null
  private noticeSlug: string | null = null
  private problemSlug: string | null = null

  /** Concurrent sign-ins share the list. A detail sheet announces only its own results. */
  noticeFor(slug: string) { return this.noticeSlug === slug ? this.notice : null }
  problemFor(slug: string) { return this.problemSlug === slug ? this.problem : null }
  /** The demo connects without a gateway. */
  isDemo = false

  /** Connects under way, by `signInKey`: Hermes's operation for each. */
  private operations = new Map<string, string>()
  private refreshing = false
  private refreshPending = false
  private generation = 0
  private catalogs = new Map<string, Promise<ConnectorCatalog>>()
  private editing = new Set<string>()

  constructor(
    profile: string,
    private readonly rpc: RPCSource,
    private readonly pollIntervalMs = 2000
  ) {
    super()
    this.profile = profile
  }

  /** Reloads the apps and which are connected. Keeps the old list if the reload fails. */
  async refresh() {
    const rpc = this.rpc()
    if (this.isDemo || !rpc) return
    if (this.refreshing) {
      this.refreshPending = true
      return
    }
    this.refreshing = true
    const generation = this.generation
    try {
      const listed = await rpc.request<unknown>('connectors.list', { owner, profile: this.profile }, 45_000)
      if (generation !== this.generation || this.rpc() !== rpc) return
      if (!isObject(listed) || listed.available !== true) {
        this.connectors = []
        this.phase = 'unavailable'
        return
      }
      const [catalog, accounts] = await Promise.all([
        rpc.request<unknown>('connectors.catalog', { profile: this.profile }).catch(() => null),
        rpc.request<unknown>('connectors.accounts', { profile: this.profile }).catch(() => null)
      ])
      if (generation !== this.generation || this.rpc() !== rpc) return
      this.connectors = mergeConnectors(listed, catalog, accounts)
      this.phase = 'ready'
    } catch (error) {
      if (generation !== this.generation || this.rpc() !== rpc) return
      if (rpcCode(error) === 4031) {
        this.connectors = []
        this.phase = 'unavailable'
      } else if (this.phase !== 'ready') {
        this.phase = 'failed'
        this.failure = describeConnectorError(error)
      }
    } finally {
      this.refreshing = false
      // A sign-in can finish while an older snapshot is still on its way.
      if (this.refreshPending) {
        this.refreshPending = false
        void this.refresh()
      }
      this.changed()
    }
  }

  /** The sign-ins of one app, its accounts' and a new one's alike. */
  attemptsOf(slug: string): Array<{ target: SignInTarget; state: Connecting }> {
    return [...this.connecting].flatMap(([key, state]) => {
      const target = signInTargetOf(slug, key)
      return target ? [{ target, state }] : []
    })
  }

  /** Signs in to the app's first account. One that already has accounts takes `addAccount` or `reconnectAccount`. */
  connect(connector: Connector, open: (url: string | null) => void) {
    return this.signIn(connector, firstAccount, open)
  }

  /** Signs in to one more account, called `alias`. The others stay as they are. */
  addAccount(connector: Connector, alias: string, open: (url: string | null) => void) {
    return this.signIn(connector, { kind: 'add', alias }, open)
  }

  /** Signs in again to one account, working or not. */
  reconnectAccount(connector: Connector, id: string, open: (url: string | null) => void) {
    return this.signIn(connector, { kind: 'again', id }, open)
  }

  /**
   * Starts a sign-in, opens the vendor's page with `open`, and waits until Hermes says it's done,
   * the attempt fails or five minutes pass. `open(null)`: no page is coming.
   */
  async signIn(connector: Connector, target: SignInTarget, open: (url: string | null) => void) {
    let opened = false
    const attempt: Attempt = {
      connector,
      target,
      key: signInKey(connector.slug, target),
      before: connector.accounts ?? [],
      open: (url) => {
        if (opened) return
        opened = true
        open(url)
      }
    }
    const others = this.attemptsOf(connector.slug).filter(({ target: other }) => other.kind === target.kind && signInKey(connector.slug, other) !== attempt.key)
    const current = this.connecting.get(attempt.key)
    const addsAnother = target.kind === 'add' && others.some(({ state }) => state.kind !== 'failed')
    if ((current && current.kind !== 'failed') || addsAnother) return attempt.open(null)
    // The form adds one at a time, so a failure under another name is over once it tries again.
    if (target.kind === 'add') for (const other of others) this.connecting.delete(signInKey(connector.slug, other.target))
    this.notice = null
    this.problem = null
    const starting: Connecting = { kind: 'starting' }
    this.setConnecting(attempt.key, starting)
    try {
      if (this.isDemo) {
        attempt.open(null)
        const waiting: Connecting = { kind: 'waiting' }
        this.setConnecting(attempt.key, waiting)
        await sleep(2000)
        if (this.connecting.get(attempt.key) === waiting) this.finishDemo(attempt)
        return
      }
      const rpc = this.rpc()
      if (!rpc) throw new Error('Reconnect to Hermes and try again.')
      if (target.kind !== 'first') await this.checkBefore(attempt, rpc)
      if (this.connecting.get(attempt.key) !== starting) return
      const started = await rpc.request<unknown>('connectors.connect', { owner, profile: this.profile, ...connectParams(connector.slug, target) }, 45_000)
      const id = isObject(started) ? str(started.op_id) : undefined
      if (!id) throw new Error(notUnderstood)
      if (this.connecting.get(attempt.key) !== starting) return await this.skip(connector, id)
      this.operations.set(attempt.key, id)
      if (await this.settle(attempt, id, started)) return
      await this.wait(attempt, id)
    } catch (error) {
      if (this.connecting.get(attempt.key) === starting) this.fail(attempt, target.kind === 'first' ? describeConnectorError(error) : describeAccountError(error))
    } finally {
      attempt.open(null)
    }
  }

  /**
   * Asks for the accounts as they are now. A name another device just used would sign in to that
   * account, and "it worked" can only be told by what wasn't there before.
   */
  private async checkBefore(attempt: Attempt, rpc: NonNullable<ReturnType<RPCSource>>) {
    const { connector, target } = attempt
    const accounts = await this.readAccounts(connector.slug, rpc)
    attempt.before = accounts
    if (target.kind === 'add') {
      const problem = aliasProblem(target.alias, accounts)
      if (problem) throw new Error(problem)
    }
    if (target.kind === 'again' && !accounts.some((account) => account.id === target.id)) throw new Error('Hermes no longer has that account. Refresh the accounts.')
  }

  private async readAccounts(slug: string, rpc: NonNullable<ReturnType<RPCSource>>): Promise<ConnectorAccount[]> {
    const reply = await rpc.request<unknown>('connectors.accounts', { profile: this.profile })
    if (!isObject(reply) || !Array.isArray(reply.accounts)) throw new Error(notUnderstood)
    return byConnector(reply).get(slug) ?? []
  }

  /** Reads the app's row in an operation snapshot. Returns whether the sign-in is over; opens the page the first time one comes. */
  private async settle(attempt: Attempt, operation: string, snapshot: unknown): Promise<boolean> {
    const { connector, target } = attempt
    const rows = isObject(snapshot) && Array.isArray(snapshot.targets) ? snapshot.targets : null
    const row = rows?.map(parseTarget).find((item): item is ConnectionTarget => item?.name === connector.slug)
    // An answer about another account says nothing about this one.
    if (!row || (target.kind === 'add' && row.alias !== undefined && row.alias !== target.alias)) throw new Error(notUnderstood)
    attempt.connectionId = row.connectionId ?? attempt.connectionId
    switch (row.state) {
      case 'connected':
        if (target.kind === 'first') this.finishFirst(attempt)
        else await this.confirm(attempt, operation, true)
        return true
      case 'skipped':
        this.end(attempt)
        return true
      case 'expired':
      case 'not_connected':
        this.fail(attempt, notInTime)
        return true
      case 'failed':
        this.fail(attempt, row.detail ?? 'The sign-in didn’t finish. Try again.')
        return true
      default:
        if (isObject(snapshot) && snapshot.settled === true) {
          this.fail(attempt, notInTime)
          return true
        }
        if (row.connectURL && this.connecting.get(attempt.key)?.kind === 'starting') {
          this.setConnecting(attempt.key, { kind: 'waiting' })
          attempt.open(row.connectURL)
        }
        return false
    }
  }

  private async wait(attempt: Attempt, operation: string) {
    const { key } = attempt
    const params = { owner, profile: this.profile, op_id: operation }
    const deadline = Date.now() + 6 * 60_000
    let first = true
    while (this.operations.get(key) === operation && Date.now() < deadline) {
      if (!first) await sleep(this.pollIntervalMs)
      first = false
      const rpc = this.rpc()
      if (this.operations.get(key) !== operation) return
      if (!rpc) continue
      try {
        const snapshot = await rpc.request<unknown>('connectors.operation.status', params)
        if (this.operations.get(key) !== operation) return
        if (await this.settle(attempt, operation, snapshot)) return
      } catch (error) {
        if (this.operations.get(key) !== operation) return
        if (rpcCode(error) === 4004) {
          // Hermes let go of it; the list says how it ended.
          if (attempt.target.kind !== 'first') return await this.confirm(attempt, operation, false)
          this.end(attempt)
          await this.refresh()
          return
        }
      }
    }
    if (this.operations.get(key) === operation) this.fail(attempt, notInTime)
  }

  /**
   * Hermes can say "connected" for another account that already worked, so its list has to show this one.
   * `connected`: it did say so, and didn't only let go of the operation.
   */
  private async confirm(attempt: Attempt, operation: string, connected: boolean) {
    const { connector, target, key, before } = attempt
    this.setConnecting(key, { kind: 'checking' })
    for (let look = 0; look < 4; look++) {
      if (look > 0) await sleep(this.pollIntervalMs)
      const rpc = this.rpc()
      const accounts = rpc ? await this.readAccounts(connector.slug, rpc).catch(() => null) : null
      if (this.operations.get(key) !== operation) return
      const account = accounts && signedInAccount(target, accounts, before, attempt.connectionId, connected)
      if (!accounts || !account) continue
      this.end(attempt)
      this.replaceAccounts(connector.slug, accounts)
      this.announce(connector, target, account, accounts)
      void this.refresh()
      return
    }
    this.fail(attempt, target.kind === 'add'
      ? `Hermes didn’t list a new account called “${target.alias}”. It may not take another account for ${connector.name}.`
      : 'Hermes doesn’t show this account as signed in yet. Refresh the accounts, then try again.')
    void this.refresh()
  }

  private replaceAccounts(slug: string, accounts: ConnectorAccount[]) {
    this.generation++
    this.connectors = this.connectors.map((row) =>
      row.slug === slug ? { ...row, accounts, accountIds: accounts.map((account) => account.id), isConnected: accounts.some((account) => account.active), statusReason: undefined } : row
    )
  }

  private announce(connector: Connector, target: SignInTarget, account: ConnectorAccount, accounts: ConnectorAccount[]) {
    const name = account.alias || account.label || connector.name
    // The vendor's page signs in whoever the browser already is, so the same person twice is an easy slip.
    const twin = target.kind === 'add' && account.label && account.label !== connector.name ? accounts.find((other) => other.id !== account.id && other.label === account.label) : undefined
    this.noticeSlug = connector.slug
    this.notice = target.kind === 'add' ? `Added “${name}”.` : target.kind === 'again' ? `Signed in to “${name}” again.` : `Connected ${connector.name}.`
    if (twin) this.notice += ` It has the same ${connector.name} sign-in as “${twin.alias || twin.label}”. If that’s not what you wanted, change its sign-in.`
    this.changed()
  }

  private finishFirst(attempt: Attempt) {
    const { connector } = attempt
    this.end(attempt)
    this.generation++
    this.connectors = this.connectors.map((item) => (item.slug === connector.slug ? { ...item, isConnected: true, statusReason: undefined } : item))
    this.noticeSlug = connector.slug
    this.notice = `Connected ${connector.name}.`
    this.changed()
    void this.refresh()
  }

  private finishDemo(attempt: Attempt) {
    const { connector, target } = attempt
    const held = (this.connectors.find((row) => row.slug === connector.slug)?.accounts ?? []).map((account) => ({ ...account, isNewest: false }))
    const id = target.kind === 'again' ? target.id : `demo-${connector.slug}${target.kind === 'add' ? `-${target.alias}` : ''}`
    const known = held.find((account) => account.id === id)
    const account: ConnectorAccount = known
      ? { ...known, status: 'active', active: true, isNewest: true, statusReason: undefined }
      : { id, label: target.kind === 'add' ? `${target.alias}@example.com` : connector.name, alias: target.kind === 'add' ? target.alias : '', status: 'active', active: true, isNewest: true }
    const accounts = known ? held.map((item) => (item.id === id ? account : item)) : [...held, account]
    this.end(attempt)
    this.replaceAccounts(connector.slug, accounts)
    this.announce(connector, target, account, accounts)
  }

  private end({ key }: Attempt) {
    this.operations.delete(key)
    this.setConnecting(key, null)
  }

  private fail({ key }: Attempt, message: string) {
    this.operations.delete(key)
    this.setConnecting(key, { kind: 'failed', message })
  }

  /** Stops waiting for a sign-in here and on the gateway, or clears a failed one. */
  async cancelConnecting(connector: Connector, target: SignInTarget = firstAccount) {
    const key = signInKey(connector.slug, target)
    const operation = this.operations.get(key)
    this.operations.delete(key)
    this.setConnecting(key, null)
    if (operation) await this.skip(connector, operation)
  }

  private async skip(connector: Connector, operation: string) {
    const result = { targets: [{ name: connector.slug, status: 'skipped' }] }
    await this.rpc()?.request('connection.respond', { owner, profile: this.profile, op_id: operation, result }).catch(() => undefined)
  }

  /** Never expand one confirmation to every account on the service. */
  async disconnect(connector: Connector) {
    const id = connector.accountIds.length === 1 ? connector.accountIds[0] : null
    if (!id) {
      this.problemSlug = connector.slug
      this.problem = connector.accountIds.length ? 'Choose one account to disconnect.' : 'Refresh to find the account to disconnect.'
      this.changed()
      return
    }
    await this.disconnectAccount(connector, id)
  }

  disconnectAccount(connector: Connector, id: string) {
    return this.changeAccount(connector, id, null)
  }

  renameAccount(connector: Connector, id: string, alias: string) {
    return this.changeAccount(connector, id, alias.trim())
  }

  private async changeAccount(connector: Connector, id: string, alias: string | null): Promise<boolean> {
    const { slug } = connector
    const target = this.connectors.find(row => row.slug === slug)
    if (this.editing.has(slug) || !target?.accountIds.includes(id) || !connector.accountIds.includes(id) || alias === '') return false
    this.notice = null
    this.problem = null
    const refused = alias === null ? null : aliasProblem(alias, (target.accounts ?? []).filter((account) => account.id !== id))
    if (refused) {
      this.problemSlug = slug
      this.problem = refused
      this.changed()
      return false
    }
    this.editing.add(slug)
    const remove = alias === null
    if (remove) this.disconnecting.add(slug)
    this.changed()
    try {
      if (!this.isDemo) {
        const rpc = this.rpc()
        if (!rpc) throw new Error()
        const params = { profile: this.profile, connection_id: id }
        const result = remove
          ? await rpc.request<unknown>('connectors.accounts.remove', params)
          : await rpc.request<unknown>('connectors.accounts.rename', { ...params, alias })
        if (!isObject(result) || rpc !== this.rpc() || result.ok === false ||
          (result.connector !== undefined && result.connector !== slug) ||
          (result.connection_id !== undefined && result.connection_id !== id)) throw new Error()
        if (remove ? result.status !== 'removed' && result.ok !== true : result.connection_id !== id || result.alias !== alias) throw new Error()
      }
      this.generation++
      this.connectors = this.connectors.map(row => {
        if (row.slug !== slug) return row
        const accounts = (row.accounts ?? []).flatMap(a => a.id !== id ? [a] : alias === null ? [] : [{ ...a, alias }])
        if (!remove) return { ...row, accounts }
        const accountIds = row.accountIds.filter(key => key !== id)
        return { ...row, accountIds, accounts, isConnected: accounts.some(a => a.active), statusReason: undefined }
      })
      this.noticeSlug = slug
      this.notice = remove ? 'Account disconnected.' : 'Account renamed.'
      // Its sign-in went with it, and Hermes may now use another account when none is named.
      if (remove) this.connecting.delete(signInKey(slug, { kind: 'again', id }))
      if (remove && target.accounts?.some((account) => account.id === id && account.isNewest)) void this.refresh()
      return true
    } catch (error) {
      this.problemSlug = slug
      const reason = jsonRpcErrorReason(error)
      this.problem = reason === 'ALIAS_TAKEN' || reason === 'CONNECTION_NOT_FOUND' ? describeAccountError(error) : 'Couldn’t confirm the change. Refresh the accounts and try again.'
      return false
    } finally {
      this.editing.delete(slug)
      this.disconnecting.delete(slug)
      this.changed()
    }
  }

  /** The catalog describes potential capabilities, not the signed-in account's grants. */
  async loadTools(connector: Connector, refresh = false): Promise<ConnectorCatalog> {
    const { slug } = connector
    const pending = this.catalogs.get(slug)
    if (pending) return pending
    if (!this.connectors.some(row => row.slug === slug)) throw new Error('Refresh the accounts first.')
    if (this.isDemo) return { stale: false, tools: [
      { slug: 'search', name: 'Search', description: 'Find a record by name.', facet: 'read', deprecated: false },
      { slug: 'create', name: 'Create', description: 'Add a record.', facet: 'write', deprecated: false },
      { slug: 'delete', name: 'Delete', description: 'Remove a record.', facet: 'destructive', deprecated: false }
    ] }
    const rpc = this.rpc()
    if (!rpc) throw new Error('Reconnect to Hermes and try again.')
    const request = rpc.request<unknown>('connectors.tools', { profile: this.profile, slug, refresh }, 45_000)
      .then(reply => parseConnectorTools(reply, slug))
      .catch(() => { throw new Error('Hermes couldn’t load this tool catalog. Check the connection and try again.') })
      .finally(() => this.catalogs.delete(slug))
    this.catalogs.set(slug, request)
    return request
  }

  /** The demo's apps. */
  showDemo(connectors: Connector[]) {
    this.isDemo = true
    this.connectors = connectors.map(row => ({ ...row, accounts: row.accounts ?? row.accountIds.map(id => ({
      id, label: row.name, alias: '', active: row.isConnected, status: row.isConnected ? 'active' : 'inactive'
    })) }))
    this.phase = 'ready'
    this.changed()
  }

  private setConnecting(key: string, connecting: Connecting | null) {
    if (connecting) this.connecting.set(key, connecting)
    else this.connecting.delete(key)
    this.changed()
  }
}
