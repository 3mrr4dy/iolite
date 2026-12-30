/** The chat a clicked notification asked for, as sw.js keeps it until a page has opened it. */
export interface PendingOpen {
  gateway: string | null
  chat: string | null
  /** When it was clicked: tells one click from another, and an old one is dropped. */
  at: number
}

/** How long a click waits for a page: long enough to start slowly or sign in, not to surprise you later. */
export const pendingOpenMs = 5 * 60_000

/** A kept click, checked: it crossed from another context. */
export function parsePendingOpen(value: unknown, now = Date.now()): PendingOpen | null {
  if (!value || typeof value !== 'object') return null
  const { gateway, chat, at } = value as Record<string, unknown>
  if (typeof at !== 'number' || now - at > pendingOpenMs || at > now + 5_000) return null
  return { gateway: typeof gateway === 'string' ? gateway : null, chat: typeof chat === 'string' ? chat : null, at }
}
