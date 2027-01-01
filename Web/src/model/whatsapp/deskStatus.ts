/**
 * What the `whatsapp-desk` plugin says about the WhatsApp Bot's private replies: counts and times,
 * never a message, name or number. Read strictly, so an answer that isn't the one agreed on is
 * "couldn't be read" and never a made-up 0.
 */

/** How the reply worker answered its own ping. It says nothing about WhatsApp being online. */
export type WorkerState = 'ready' | 'unreachable' | 'unexpected' | 'not_configured'

/** Replies whose state changed in the last 24 hours, each counted once. */
export interface DeskOutcomes {
  total: number
  processing: number
  queued: number
  sent: number
  failed: number
  unknown: number
  lastChange: number | null
}

/** What's in the queue at this moment, each counted once in `waiting`…`leaseExpired`. */
export interface DeskQueue {
  total: number
  waiting: number
  running: number
  retryWait: number
  leaseExpired: number
  /** How many of those had begun sending. Already counted above, so it's never added to them. */
  fenced: number
  oldestReceived: number | null
}

/** One setting as the plugin found it. On is set up, and says nothing about WhatsApp being online. */
export type DeskSwitch = 'on' | 'off' | 'unreadable'

/** What replies need besides the worker and its model. */
export interface DeskReception {
  /** A default, active WhatsApp sender. */
  sender: DeskSwitch
  /** The owner's own permission to get private replies. */
  owner: DeskSwitch
}

/** Every reply still waiting for the provider to confirm it, however old. Neither the queue nor the last day's outcomes. */
export interface DeskUnconfirmed {
  total: number
  /** How many of those have no time. With any, the oldest isn't known. */
  undated: number
  oldest: number | null
}

export interface DeskStatus {
  checkedAt: number
  worker: WorkerState
  configured: { assistant: boolean; ownerBridge: boolean }
  /** `null` when the plugin couldn't read it, which isn't the same as nothing there. */
  outcomes: DeskOutcomes | null
  queue: DeskQueue | null
  /** `undefined` from a plugin too old to say, which isn't the same as on. */
  reception: DeskReception | undefined
  /** `undefined` from a plugin too old to say, `null` when it couldn't be read. */
  unconfirmed: DeskUnconfirmed | null | undefined
}

export type DeskRefusal = 'busy' | 'unavailable' | 'profile_only'

class Unreadable extends Error {}

type Fields = Record<string, unknown>
const isFields = (value: unknown): value is Fields => typeof value === 'object' && value !== null && !Array.isArray(value)

function fields(value: unknown): Fields {
  if (!isFields(value)) throw new Unreadable()
  return value
}

function flag(value: unknown): boolean {
  if (typeof value !== 'boolean') throw new Unreadable()
  return value
}

function count(value: unknown): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) throw new Unreadable()
  return value
}

function time(value: unknown): number {
  if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(value)) throw new Unreadable()
  const at = Date.parse(value)
  if (Number.isNaN(at)) throw new Unreadable()
  return at
}

const timeOrNone = (value: unknown) => (value === null ? null : time(value))

function adds(total: number, ...parts: number[]) {
  if (parts.reduce((sum, part) => sum + part, 0) !== total) throw new Unreadable()
}

function outcomes(value: unknown): DeskOutcomes | null {
  if (value === null) return null
  const from = fields(value)
  const read: DeskOutcomes = {
    total: count(from.total),
    processing: count(from.processing),
    queued: count(from.queued),
    sent: count(from.sent),
    failed: count(from.failed),
    unknown: count(from.unknown),
    lastChange: timeOrNone(from.last_change_at)
  }
  adds(read.total, read.processing, read.queued, read.sent, read.failed, read.unknown)
  return read
}

function queue(value: unknown): DeskQueue | null {
  if (value === null) return null
  const from = fields(value)
  const read: DeskQueue = {
    total: count(from.total),
    waiting: count(from.waiting),
    running: count(from.running),
    retryWait: count(from.retry_wait),
    leaseExpired: count(from.lease_expired),
    fenced: count(from.fenced),
    oldestReceived: timeOrNone(from.oldest_received_at)
  }
  adds(read.total, read.waiting, read.running, read.retryWait, read.leaseExpired)
  if (read.fenced > read.total) throw new Unreadable()
  return read
}

const switches: readonly unknown[] = ['on', 'off', 'unreadable'] satisfies DeskSwitch[]

function oneSwitch(value: unknown): DeskSwitch {
  if (!switches.includes(value)) throw new Unreadable()
  return value as DeskSwitch
}

function reception(value: unknown): DeskReception | undefined {
  if (value === undefined) return undefined
  const from = fields(value)
  return { sender: oneSwitch(from.sender), owner: oneSwitch(from.owner) }
}

function unconfirmed(value: unknown): DeskUnconfirmed | null | undefined {
  if (value === undefined || value === null) return value
  const from = fields(value)
  const read: DeskUnconfirmed = { total: count(from.total), undated: count(from.undated), oldest: timeOrNone(from.oldest_at) }
  // One without a time could be the oldest, so a time beside it would be a guess.
  const isDated = read.total > 0 && read.undated === 0
  if (read.undated > read.total || isDated !== (read.oldest !== null)) throw new Unreadable()
  return read
}

const workerStates: readonly unknown[] = ['ready', 'unreachable', 'unexpected', 'not_configured'] satisfies WorkerState[]
const refusals: readonly unknown[] = ['busy', 'unavailable', 'profile_only'] satisfies DeskRefusal[]

/** The plugin's own "no", which it may send with a 200 or an error status. */
export function deskRefusal(answer: unknown): DeskRefusal | null {
  if (!isFields(answer) || answer.ok !== false) return null
  return refusals.includes(answer.error) ? (answer.error as DeskRefusal) : 'unavailable'
}

/** The status, or `null` when the answer isn't one this version understands. */
export function parseDeskStatus(answer: unknown): DeskStatus | null {
  try {
    const from = fields(answer)
    if (from.ok !== true || from.version !== 1 || from.window_hours !== 24 || !workerStates.includes(from.bridge)) return null
    const configured = fields(from.configured)
    return {
      checkedAt: time(from.checked_at),
      worker: from.bridge as WorkerState,
      configured: { assistant: flag(configured.assistant), ownerBridge: flag(configured.owner_bridge) },
      outcomes: outcomes(from.outcomes),
      queue: queue(from.queue),
      reception: reception(from.reception),
      unconfirmed: unconfirmed(from.unconfirmed)
    }
  } catch (error) {
    if (error instanceof Unreadable) return null
    throw error
  }
}
