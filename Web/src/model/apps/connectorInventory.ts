import { targetTitle } from '@/model/apps/connectionTarget'
import { isObject, nonBlank, str } from '@/model/routines/routine'

export interface Connector {
  slug: string
  name: string
  summary?: string
  category?: string
  isConnected: boolean
  /** The vendor's words when the account needs attention. */
  statusReason?: string
  /** Its accounts' IDs, which Disconnect removes. Retired ones are left alone. */
  accountIds: string[]
  accounts?: ConnectorAccount[]
  /** `false`: the gateway says this app takes one account. Absent: it doesn't say. */
  multipleAccounts?: boolean
}

export interface ConnectorAccount {
  id: string
  label: string
  alias: string
  status: string
  /** It works: its sign-in is good. */
  active: boolean
  /** Hermes's pick when a Bot names no account: the newest one that works. */
  isNewest?: boolean
  /** The vendor's words when it stopped working. */
  statusReason?: string
}

export interface ConnectorTool {
  slug: string
  name: string
  description: string
  facet: 'read' | 'write' | 'destructive' | 'unclassified'
  deprecated: boolean
}

export interface ConnectorCatalog {
  tools: ConnectorTool[]
  stale: boolean
}

/** Neither arbitrary provider fields nor credentials belong in a view model. */
export function byConnector(reply: unknown) {
  const accounts = new Map<string, ConnectorAccount[]>()
  for (const row of isObject(reply) && Array.isArray(reply.accounts) ? reply.accounts : []) {
    if (!isObject(row) || row.disabled === true) continue
    const slug = nonBlank(row.connector)?.toLowerCase()
    const id = nonBlank(row.connection_id)
    if (!slug || !id) continue
    const group = accounts.get(slug) ?? []
    if (group.some(a => a.id === id)) continue
    const status = nonBlank(row.status) ?? (row.active ? 'active' : 'unknown')
    const label = nonBlank(row.label)
    const alias = nonBlank(row.alias)
    group.push({
      id, label: label && label !== id ? label : '', alias: alias && alias !== id ? alias : '',
      // Hermes's `active` marks only the newest working account, so `status` says which ones work.
      status, active: status === 'active', isNewest: status === 'active' && row.active === true,
      statusReason: status === 'active' ? undefined : nonBlank(row.status_reason)
    })
    accounts.set(slug, group)
  }
  return accounts
}

export function parseConnectorTools(reply: unknown, connector: string): ConnectorCatalog {
  if (!isObject(reply) || reply.connector !== connector || !Array.isArray(reply.tools)) throw new Error('The tool catalog is unavailable.')
  const tools = new Map<string, ConnectorTool>()
  for (const row of reply.tools) {
    if (!isObject(row)) continue
    const slug = nonBlank(row.slug)
    const name = nonBlank(row.name)
    if (!slug || !name || tools.has(slug)) continue
    const facet = row.facet === 'read' || row.facet === 'write' || row.facet === 'destructive' ? row.facet : 'unclassified'
    tools.set(slug, { slug, name, description: nonBlank(row.description) ?? '', facet, deprecated: row.deprecated === true })
  }
  return { stale: reply.stale === true, tools: [...tools.values()] }
}

/** The catalog names every app on offer; the list says which are connected. Connected first. */
export function mergeConnectors(listed: unknown, catalog: unknown, accounts: unknown): Connector[] {
  const rows = new Map<string, { connected: boolean; reason?: string }>()
  for (const item of isObject(listed) && Array.isArray(listed.connectors) ? listed.connectors : []) {
    const slug = isObject(item) ? str(item.connector)?.toLowerCase() : undefined
    if (!slug || !isObject(item) || item.enabled === false) continue
    rows.set(slug, { connected: item.connected === true, reason: nonBlank(item.status_reason) })
  }
  const groups = byConnector(accounts)
  const entries: Array<{ slug: string; name: string; summary?: string; category?: string; multipleAccounts?: boolean }> = []
  for (const item of isObject(catalog) && Array.isArray(catalog.connectors) ? catalog.connectors : []) {
    const slug = isObject(item) ? str(item.slug)?.toLowerCase() : undefined
    if (!slug || !isObject(item)) continue
    entries.push({ slug, name: nonBlank(item.name) ?? targetTitle(slug), summary: nonBlank(item.description), category: nonBlank(item.category), multipleAccounts: typeof item.multiple_accounts === 'boolean' ? item.multiple_accounts : undefined })
  }
  for (const slug of new Set([...rows.keys(), ...groups.keys()])) if (!entries.some((entry) => entry.slug === slug)) entries.push({ slug, name: targetTitle(slug) })
  return entries
    .map((entry) => ({
      ...entry,
      isConnected: rows.get(entry.slug)?.connected ?? groups.get(entry.slug)?.some(a => a.active) ?? false,
      statusReason: rows.get(entry.slug)?.reason,
      accountIds: groups.get(entry.slug)?.map(a => a.id) ?? [],
      accounts: groups.get(entry.slug) ?? []
    }))
    .sort((a, b) => (a.isConnected === b.isConnected ? (a.name < b.name ? -1 : a.name > b.name ? 1 : 0) : a.isConnected ? -1 : 1))
}
