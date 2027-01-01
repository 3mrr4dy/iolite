/**
 * Web only: what you've written to routine results and the gateway may not have, kept in this browser
 * like a chat's draft. One localStorage entry per gateway, by result, deleted with the gateway's
 * other keeps when it signs out, and kept while its sign-in is only expired.
 *
 * Apart from `Drafts`, whose entries belong to chats: those are renamed, listed and shared with your
 * other devices as chats. Written at once, as a reply's submission ID must be here before it goes.
 */
import { isObject, str } from '@/gateway/json'
import { local } from '@/lib/storage'
import { GatewayStore } from '@/model/gateway/store'
import type { UndeliveredReply } from '@/model/routines/inboxChat'

export interface KeptWords {
  draft: string
  /** An unchanged reply put back in the box still belongs to this submission. */
  retryId?: string
  undelivered: UndeliveredReply[]
}

type Stored = KeptWords & { at: number }

export const routineRepliesKey = (gatewayId: string) => `routineReplies.${gatewayId}`
GatewayStore.onWipe((gatewayId) => local.set(routineRepliesKey(gatewayId), null))

/** As many as the Inbox lists. Above it the oldest drafts go; a reply that may have been sent never does. */
export const keptRepliesLimit = 200

const nothing: KeptWords = { draft: '', undelivered: [] }
const isUnsure = (item: UndeliveredReply) => item.failure === undefined
const isSame = (a: KeptWords, b: KeptWords) => JSON.stringify([a.draft, a.retryId, a.undelivered]) === JSON.stringify([b.draft, b.retryId, b.undelivered])
const isEmpty = (words: KeptWords) => words.draft === '' && words.undelivered.length === 0

function parseReply(value: unknown): UndeliveredReply[] {
  const [id, text] = isObject(value) ? [str(value.id), str(value.text)] : []
  if (!id || !text) return []
  const failure = str((value as { failure?: unknown }).failure)
  return [{ id, text, ...(failure === undefined ? {} : { failure }) }]
}

export class ReplyKeeps {
  /** What storage held for a result when this page last read or wrote it, to tell its own changes from another tab's. */
  private readonly base = new Map<string, KeptWords>()

  /** `gatewayId` `null` keeps nothing past the page, as the demo does. */
  constructor(private readonly gatewayId: string | null) {}

  read(id: string): KeptWords {
    const words = this.stored().get(id) ?? nothing
    // Unreadable for now: what it held may be there still.
    if (local.isReadable()) this.base.set(id, words)
    return words
  }

  /**
   * Whether a reload can find nothing here for `id` that says otherwise than this page: the demo, or a
   * browser that refuses storage and never held any of it. A reply may then go with its ID kept in the
   * page alone, as chats do.
   */
  isPageOnly(id: string): boolean {
    return this.gatewayId === null || (!local.isReadable() && isEmpty(this.base.get(id) ?? nothing))
  }

  /** Writes what changed here, leaving what another tab changed since. Returns whether storage holds it now. */
  save(id: string, words: KeptWords): boolean {
    if (this.gatewayId === null) return true
    const base = this.base.get(id) ?? nothing
    if (isSame(base, words)) return true
    // What it held stays in `base`: it may be there still, and the next change tries again.
    if (!local.isReadable()) return false
    const all = this.stored()
    const now = all.get(id) ?? nothing
    const has = (list: UndeliveredReply[], item: UndeliveredReply) => list.some((other) => other.id === item.id)
    const box = words.draft === base.draft && words.retryId === base.retryId ? now : words
    const next: KeptWords = {
      draft: box.draft,
      ...(box.retryId ? { retryId: box.retryId } : {}),
      undelivered: [
        ...now.undelivered.filter((item) => !has(words.undelivered, item) && !has(base.undelivered, item)),
        // One it held before and storage no longer does was settled in another tab.
        ...words.undelivered.filter((item) => has(now.undelivered, item) || !has(base.undelivered, item))
      ]
    }
    if (isEmpty(next)) all.delete(id)
    else all.set(id, { ...next, at: Date.now() })
    this.write(all)
    // Read back: full storage refuses without a word, and then the next change tries again.
    return isSame(this.read(id), next)
  }

  /** A Bot renamed on the gateway keeps its words. */
  move(from: string, to: string) {
    const all = this.stored()
    const moved: string[] = []
    for (const [id, words] of [...all]) {
      if (!id.startsWith(`${from}/`)) continue
      const next = `${to}/${id.slice(from.length + 1)}`
      all.delete(id)
      if (!all.has(next)) all.set(next, words)
      this.base.delete(id)
      moved.push(next)
    }
    if (!moved.length) return
    this.write(all)
    for (const id of moved) this.read(id)
  }

  /** A Bot that's gone. */
  forget(profile: string) {
    const all = this.stored()
    const kept = new Map([...all].filter(([id]) => !id.startsWith(`${profile}/`)))
    if (kept.size < all.size) this.write(kept)
  }

  private stored(): Map<string, Stored> {
    const found = new Map<string, Stored>()
    // A page whose browser became somebody else's may not read theirs.
    if (this.gatewayId === null || local.isStale()) return found
    const saved = local.getJSON<unknown>(routineRepliesKey(this.gatewayId), null)
    if (!isObject(saved)) return found
    for (const [id, entry] of Object.entries(saved)) {
      if (!isObject(entry)) continue
      const undelivered = Array.isArray(entry.undelivered) ? entry.undelivered.flatMap(parseReply) : []
      const draft = str(entry.draft) ?? ''
      const retryId = draft.trim() && str(entry.retryId)
      const words = { draft, ...(retryId ? { retryId } : {}), undelivered, at: typeof entry.at === 'number' ? entry.at : 0 }
      if (!isEmpty(words)) found.set(id, words)
    }
    return found
  }

  private write(all: Map<string, Stored>) {
    if (this.gatewayId === null) return
    const extra = all.size - keptRepliesLimit
    if (extra > 0) {
      const oldest = [...all].filter(([, words]) => !words.retryId && !words.undelivered.some(isUnsure)).sort(([, a], [, b]) => a.at - b.at)
      for (const [id] of oldest.slice(0, extra)) all.delete(id)
    }
    local.setJSON(routineRepliesKey(this.gatewayId), all.size ? Object.fromEntries(all) : undefined)
  }
}
