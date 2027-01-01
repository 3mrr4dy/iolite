/**
 * Several accounts of one MCP server. Hermes has no accounts there: each is an entry of its own with
 * the same address, and its name is what tells it apart, to the Bot as to you.
 */
import { emptyServerDraft, isFromPlugin, type MCPServer, type MCPServerDraft, splitArguments } from '@/model/apps/mcpServer'

/**
 * What Hermes files a server's token under (`_env_key_for_server` in `hermes_cli/mcp_config.py`).
 * `mail-work` and `Mail work` share one, so adding the second would overwrite the first's token.
 */
const credentialKey = (name: string) => name.trim().toUpperCase().replace(/[^A-Z0-9_]/g, '_').replace(/^_+|_+$/g, '')

/** Why a new server can't be called `name`, or `null` when it can. */
export function serverNameProblem(name: string, servers: readonly MCPServer[]): string | null {
  const wanted = name.trim()
  if (wanted === '') return null
  if (servers.some((server) => server.name === wanted)) return `“${wanted}” is already here. Choose another name.`
  const clash = servers.find((server) => credentialKey(server.name) === credentialKey(wanted))
  return clash ? `Hermes would save its sign-in over the one of “${clash.name}”. Choose a name with other English letters or numbers.` : null
}

/** What its entries have in common: the address without what may be a key, or the program and all it's started with. */
function sourceOf(server: MCPServer): string | null {
  if (!server.url) return server.command ? JSON.stringify([server.command, ...server.args]) : null
  try {
    const url = new URL(server.url)
    return `${url.origin}${url.pathname.replace(/\/+$/, '')}`
  } catch {
    return server.url
  }
}

/** The other entries of the same server: its other accounts. */
export function otherAccounts(server: MCPServer, servers: readonly MCPServer[]): MCPServer[] {
  const source = sourceOf(server)
  return source === null ? [] : servers.filter((other) => other.name !== server.name && sourceOf(other) === source)
}

const joinArguments = (args: string[]) => args.map((arg) => (arg === '' || /\s/.test(arg) ? `"${arg}"` : arg)).join(' ')

/**
 * A form for another account of `server`, without its name, token or keys, which Hermes never sends
 * back. `null` when it can't be described here: a plugin's server, or arguments with quotes in them.
 */
export function anotherAccountDraft(server: MCPServer): MCPServerDraft | null {
  if (isFromPlugin(server)) return null
  const auth = server.auth === 'oauth' ? 'signIn' : server.auth === 'header' ? 'token' : 'none'
  if (server.url) return { ...emptyServerDraft(), url: server.url, auth }
  const text = joinArguments(server.args)
  if (!server.command || JSON.stringify(splitArguments(text)) !== JSON.stringify(server.args)) return null
  return { ...emptyServerDraft(), kind: 'program', command: server.command, arguments: text, env: Object.fromEntries(server.envNames.map((name) => [name, ''])) }
}

/** Its address carries something of the first account's: a query or a password, which may be its key. */
export function addressHoldsKey(address: string): boolean {
  try {
    const url = new URL(address)
    return url.search !== '' || url.username !== '' || url.password !== ''
  } catch {
    return false
  }
}
