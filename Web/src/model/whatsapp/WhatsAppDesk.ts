/**
 * The WhatsApp Bot's status on one gateway (`whatsAppDesk(gateway, contact)`), only for the Bot whose
 * profile is `whatsapp` and only where the gateway's `whatsapp-desk` plugin is on.
 *
 * Whether it's there comes from Hermes's own list of plugins, which costs the plugin nothing. The
 * status is read when it's opened and on Refresh, never on a timer: the plugin answers only a few
 * reads a minute. What was read belongs to the connection it came over, so it goes with it.
 */
import { type GatewayHTTP, GatewayHTTPFailure } from '@/gateway/http'
import { type Contact, profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { Observable } from '@/model/observable'
import { gatewayReason, isStatus, profilePath } from '@/model/profile/http'
import { type DeskRefusal, type DeskStatus, deskRefusal, parseDeskStatus } from '@/model/whatsapp/deskStatus'

const profile = 'whatsapp'
const plugin = 'whatsapp-desk'

/** The connection a read goes over. A new one, even to the same gateway, may be another account. */
export interface DeskConnection {
  id: object
  http: GatewayHTTP
}

const refusalWords: Record<DeskRefusal, string> = {
  busy: 'The status was read several times just now. Wait a minute, then refresh.',
  unavailable: 'The gateway couldn’t read the status. This doesn’t say whether WhatsApp is working.',
  profile_only: 'The gateway gives this status only to the WhatsApp Bot’s own profile.'
}

export const deskWords = {
  missing: 'The WhatsApp status plugin isn’t on for this Bot any more. Turn it on in Hermes, then refresh.',
  unreadable: 'The gateway sent a status this version of iolite can’t read. Updating iolite or the plugin may fix it.',
  noAnswer: 'The status didn’t come back. The gateway may be busy or restarting.'
}

export class WhatsAppDesk extends Observable {
  /** Whether the gateway has the plugin on; `null` until it has said. */
  available: boolean | null = null
  loading = false
  private read: { over: object; status: DeskStatus | null; failure: string | null } | null = null
  private checked: object | null = null
  private checking: object | null = null
  private turn = 0

  constructor(private connection: () => DeskConnection | null) {
    super()
  }

  /** What was last read, and nothing once the connection it came over is gone. */
  get status(): DeskStatus | null {
    return this.current?.status ?? null
  }

  get failure(): string | null {
    return this.current?.failure ?? null
  }

  private get current() {
    return this.read && this.read.over === this.connection()?.id ? this.read : null
  }

  /** Asks Hermes which plugins are on for the Bot: once a connection when it's there, again on each call until then. */
  async check(): Promise<void> {
    const connection = this.connection()
    if (!connection || this.checking === connection.id || (this.available && this.checked === connection.id)) return
    this.checking = connection.id
    try {
      const plugins = await connection.http<unknown>(profilePath('/api/dashboard/plugins', profile))
      if (this.connection()?.id !== connection.id || !Array.isArray(plugins)) return
      this.checked = connection.id
      const available = plugins.some((item: { name?: unknown; has_api?: unknown } | null) => item?.name === plugin && item.has_api === true)
      if (available === this.available) return
      this.available = available
      this.changed()
    } catch {
      // Not knowing leaves it as it was: an optional page is no reason for an error.
    } finally {
      if (this.checking === connection.id) this.checking = null
    }
  }

  /** Reads the status now. A failure replaces the numbers, so old ones are never taken for new. */
  async refresh(): Promise<void> {
    const connection = this.connection()
    if (!connection || this.loading) return
    const turn = ++this.turn
    this.loading = true
    this.changed()
    const result = await readStatus(connection.http)
    if (turn !== this.turn) return
    this.loading = false
    this.read = this.connection()?.id === connection.id ? { over: connection.id, ...result } : null
    this.changed()
  }

  /** Forgets what was read, when its page closes or the connection drops; an answer on its way is dropped too. */
  clear() {
    this.turn++
    if (!this.read && !this.loading) return
    this.read = null
    this.loading = false
    this.changed()
  }
}

async function readStatus(http: GatewayHTTP): Promise<{ status: DeskStatus | null; failure: string | null }> {
  const failed = (failure: string) => ({ status: null, failure })
  try {
    const answer = await http<unknown>(profilePath(`/api/plugins/${plugin}/status`, profile))
    const refusal = deskRefusal(answer)
    if (refusal) return failed(refusalWords[refusal])
    const status = parseDeskStatus(answer)
    return status ? { status, failure: null } : failed(deskWords.unreadable)
  } catch (error) {
    const refusal = error instanceof GatewayHTTPFailure ? deskRefusal(error.body) : null
    if (refusal) return failed(refusalWords[refusal])
    if (isStatus(error, 404)) return failed(deskWords.missing)
    // Our own server's 502 names itself and says what to check; the plugin's only says it failed.
    if (isStatus(error, 500, 502, 503, 504) && (error as GatewayHTTPFailure).code === 'gateway') return failed(deskWords.noAnswer)
    return failed(gatewayReason(error))
  }
}

const desks = new WeakMap<GatewayModel, WhatsAppDesk>()

/** The gateway's desk for the WhatsApp Bot, and `null` for every other Bot. */
export function whatsAppDesk(gateway: GatewayModel, contact: Contact | null): WhatsAppDesk | null {
  if (contact?.kind !== 'agent' || profileOf(contact) !== profile) return null
  let desk = desks.get(gateway)
  if (!desk) {
    desk = new WhatsAppDesk(() => {
      const { onlineLink: id, http } = gateway
      return id && http ? { id, http } : null
    })
    desks.set(gateway, desk)
  }
  return desk
}
