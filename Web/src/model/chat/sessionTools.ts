import { bool, field, int, obj, rows, str } from '@/gateway/json'
import { profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'

function names(value: unknown): string[] {
  return [...new Set(rows(value).flatMap(item => {
    const name = str(item) ?? str(field(item, 'name'))
    return name?.trim() ? [name.trim()] : []
  }))]
}

/** A toolset can be searched on demand. Only the names in tools are already loaded.
 * Do not pass through launch details, environment variables or connector errors. */
export function toolSummary(value: unknown) {
  const info = obj(field(value, 'info')) ?? obj(value)
  if (!info || !(Array.isArray(info.enabled_toolsets) || obj(info.tools) || Array.isArray(info.tools) || int(info.tool_count) !== undefined)) {
    throw new Error('Tool details are unavailable.')
  }
  const availability = obj(info.tool_availability)
  const unavailable = names(availability?.unavailable_toolsets)
  const disabled = names(availability?.disabled_tools)
  const groups = names(info.enabled_toolsets).filter(name => !unavailable.includes(name))
  const loaded = names(Array.isArray(info.tools) ? info.tools : Object.values(obj(info.tools) ?? {}).flat()).filter(name => !disabled.includes(name))
  return { groups, loaded, unavailable, count: int(info.tool_count) ?? loaded.length, approval: str(info.approval_mode), model: str(info.model) }
}

export async function readSessionTools(gateway: GatewayModel, id: string) {
  const contact = gateway.contact(id)
  const link = gateway.onlineLink
  const session = gateway.existingThread(id)?.sessionId
  if (!link || !session || !contact || contact.kind !== 'agent') throw new Error('Chat is offline.')
  const result = await link.request('session.info', { session_id: session, profile: profileOf(contact) })
  if (gateway.onlineLink !== link || gateway.existingThread(id)?.sessionId !== session) throw new Error('Session changed.')
  return toolSummary(result)
}

export type ConnectionState = 'connected' | 'connecting' | 'signIn' | 'off' | 'failed' | 'disconnected'

export interface ProfileConnection {
  name: string
  state: ConnectionState
  /** How many tools the connection offers the profile, which isn't how many a chat may use. */
  tools?: number
}

function connectionState(server: unknown): ConnectionState {
  const status = str(field(server, 'status'))?.toLowerCase()
  if (bool(field(server, 'disabled')) || status === 'disabled') return 'off'
  if (bool(field(server, 'needs_auth')) || status === 'needs_auth') return 'signIn'
  if (bool(field(server, 'connected')) ?? status === 'connected') return 'connected'
  if (status === 'connecting') return 'connecting'
  return status === 'failed' || status === 'error' ? 'failed' : 'disconnected'
}

/** Keeps only what the sheet shows. A server's address, launch details, tool arguments and error text stay behind. */
export function connectionSummary(value: unknown): ProfileConnection[] {
  const servers = field(value, 'servers')
  if (!Array.isArray(servers)) throw new Error('Connection details are unavailable.')
  return servers.flatMap((server): ProfileConnection[] => {
    const name = str(field(server, 'name'))?.trim()
    if (!name) return []
    const tools = field(server, 'tools')
    const count = Array.isArray(tools) ? tools.length : int(tools)
    return [{ name, state: connectionState(server), tools: count !== undefined && count >= 0 ? count : undefined }]
  })
}

/** The profile's live MCP connections. Needs no open chat, so a Bot's show even when its session can't be read. */
export async function readProfileConnections(gateway: GatewayModel, profile: string) {
  const link = gateway.onlineLink
  if (!link) throw new Error('Gateway is offline.')
  const result = await link.request('mcp.servers.status', { profile })
  if (gateway.onlineLink !== link) throw new Error('Connection changed.')
  return connectionSummary(result)
}
