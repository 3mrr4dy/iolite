/**
 * Web only: what became of a message sent just before the connection went, and of a reply that ended
 * without an answer. A mixin of `ChatThread`.
 *
 * A message sent as a turn is kept with the drafts until the gateway answers for it. When the answer
 * never comes, the gateway may or may not have it, so it's never sent again from here: the chat is
 * loaded in full, and the message goes from this list once the gateway's own copy shows it. One that
 * still isn't there waits for you, to put back in the box or dismiss. One with files keeps them: the
 * files themselves while this page is open, and after that their places on the gateway (`sendAgain`).
 */
import { describeError, isTimeout } from '@/gateway/errors'
import { at, field, rows, str } from '@/gateway/json'
import type { Attachment, AttachmentRef } from '@/model/chat/attachment'
import type { Opened } from '@/model/chat/botChat'
import type { ChatThread } from '@/model/chat/ChatThread'
import { queuedFiles, type QueuedMessage, queuedMessage } from '@/model/chat/queuedMessage'
import { linkWent } from '@/model/chat/threadOutbox'
import type { ThreadState } from '@/model/chat/threadState'
import type { HistoryMessage, TranscriptItem } from '@/model/chat/transcriptItem'

/** What you wrote yourself, with its files' places on the gateway and the files as you picked them. */
export interface TypedMessage {
  text: string
  files?: AttachmentRef[]
  originals?: Attachment[]
}

/** Its files are on the gateway but no longer on this page, so it can't go back in the box whole. */
export const canSendAgain = (item: QueuedMessage) => queuedFiles(item).length > 0 && !item.originals?.length

const sameWords = (text: string, other: string | undefined) => other !== undefined && other.trim() === text.trim()

/** An error that doesn't say whether the gateway did it: the link went, or no answer came. */
export const answerLost = (error: unknown) => linkWent(error) || isTimeout(error)

export class ThreadRecovery {
  /** A live handle can change when a tab reconnects. The stored chat survives that. */
  deliverySession(this: ChatThread): string | undefined {
    return this.storedSessionId ?? this.sessionId ?? this.lastSessionId ?? undefined
  }

  earlierChat(this: ChatThread, item: QueuedMessage): boolean {
    const here = this.deliverySession()
    return here !== undefined && item.targetSession !== undefined && item.targetSession !== here
  }

  /** A replacement Bot Chat has no receipt for the old submission. Preserve the copy for
   * review, never submit the old chat's paths or ID in the replacement. */
  holdEarlierMessages(this: ChatThread) {
    if (!this.isAttached) return
    const held = this.queue.filter((item) => this.earlierChat(item))
    if (held.length === 0) return
    this.queue = this.queue.filter((item) => !this.earlierChat(item))
    const copies = held.filter((item) => !item.isFromWidget && !item.admissionId && !this.deliveries.some((other) => other.id === item.id))
    this.deliveries = [...this.deliveries, ...copies.map((item): QueuedMessage => ({
      ...item, outbox: 'unconfirmed', copies: null, hadFiles: queuedFiles(item).length > 0
    }))]
    this.update()
  }

  /** Sent, with no word from the gateway, or turned down: they show at the end of the chat until you or its history settles them. */
  get undelivered(): QueuedMessage[] {
    return (this as unknown as ChatThread).deliveries.filter((item) => item.outbox === 'unconfirmed')
  }

  /** The newest message has no whole reply, and nothing is working on one. */
  get replyIsMissing(): boolean {
    const thread = this as unknown as ChatThread
    const after = thread.missingReplyAfter
    if (after === null || !thread.isAttached || thread.state.isRunning || thread.queue.length > 0 || thread.deliveries.length > 0 || thread.state.failure) return false
    const newest = thread.state.items.findLast((item) => item.content.kind !== 'notice' && item.content.kind !== 'background')
    return newest?.id === after
  }

  /**
   * Kept before it goes, so a page closed mid-send still has it. `typed` is what you wrote, apart from
   * its files. `replacing` is the message an edit takes the place of, while the chat still shows it.
   */
  trackDelivery(this: ChatThread, id: string, { text: typed, files = [], originals }: TypedMessage, replacing?: TranscriptItem) {
    const hasFiles = files.length > 0
    const same = (items: readonly TranscriptItem[]) => items.filter((item) => item.content.kind === 'user' && sameWords(typed, item.content.text)).length
    let copies: number | null
    if (this.historyOmitted) copies = null
    // The bubble is already in the chat, so it counts itself.
    else if (!replacing) copies = same(this.state.items)
    else {
      const index = this.state.items.findIndex((item) => item.id === replacing.id)
      // The same words among what goes would look like the edit having arrived: only its ID can say.
      copies = index < 0 || same(this.state.items.slice(index)) > 0 ? null : same(this.state.items.slice(0, index)) + 1
    }
    this.deliveries = [...this.deliveries, queuedMessage(id, typed, { targetSession: this.deliverySession(), outbox: 'confirming', copies: hasFiles ? null : copies, ...(hasFiles && { hadFiles: true, files, originals }) })]
    this.update()
  }

  /** Sends one with files again as it was, under its own ID: a gateway that has it answers with the first one's receipt. */
  sendAgain(this: ChatThread, item: QueuedMessage) {
    const current = this.deliveries.find((other) => other.id === item.id && other.outbox === 'unconfirmed')
    if (!current || !canSendAgain(current) || this.earlierChat(current)) return
    this.deliveries = this.deliveries.filter((other) => other !== current)
    this.queue = [...this.queue, queuedMessage(current.id, current.text, { targetSession: current.targetSession, outbox: 'waiting', files: current.files, originals: current.originals })]
    this.outboxPaused = false
    this.update()
    this.flushOutbox()
  }

  /** The gateway has it, or you took care of it. */
  settleDelivery(this: ChatThread, id: string) {
    if (!this.deliveries.some((item) => item.id === id)) return
    this.deliveries = this.deliveries.filter((item) => item.id !== id)
    this.update()
  }

  /** A send that failed: `failure` says why only when the gateway turned it down. No answer isn't a no. */
  deliveryFailed(this: ChatThread, id: string, error: unknown) {
    this.deliveryUnsure(id, answerLost(error) ? undefined : describeError(error))
  }

  /** It shows at the end of the chat from now on, for you to check. */
  deliveryUnsure(this: ChatThread, id: string, failure?: string) {
    this.deliveries = this.deliveries.map((item) => (item.id === id ? { ...item, outbox: 'unconfirmed', failure } : item))
    this.update()
  }

  /** Looks for them in the chat as the gateway has it. Only finding one says anything: a missing one may still be on its way. */
  reconcileDeliveries(this: ChatThread, opened: Opened) {
    this.holdEarlierMessages()
    const stored = new Set(opened.history.flatMap((message) => (message.role === 'user' && message.submissionId ? [message.submissionId] : [])))
    // Queued by a try that went unheard, or taken back by one: in the chat already.
    if (stored.size > 0) this.queue = this.queue.filter((item) => !stored.has(item.id))
    if (this.deliveries.length === 0) return
    const known = new Set([
      ...stored,
      ...rows(field(opened.queue, 'pending')).flatMap((row) => str(field(row, 'input_id')) ?? [])
    ])
    const said = this.state.items.flatMap((item) => (item.content.kind === 'user' ? [item.content.text] : []))
    this.deliveries = this.deliveries.filter((item) => {
      if (this.earlierChat(item)) return true
      if (known.has(item.id)) return false
      // Another device can send the same words. Only legacy histories without submission IDs
      // need the copy count. A different ID on a matching prompt is never our receipt.
      return stored.size > 0 || opened.historyOmitted || item.copies == null || said.filter((text) => sameWords(item.text, text)).length < item.copies
    })
  }

  /** An event that names the message proves it arrived. */
  confirmFromEvent(this: ChatThread, payload: unknown) {
    if (this.deliveries.length === 0) return
    for (const id of [str(field(payload, 'submission_id')), str(field(payload, 'user_submission_id')), str(at(payload, 'persisted_turn', 'submission_id'))]) {
      if (id !== undefined) this.deliveries = this.deliveries.filter((item) => item.id !== id || this.earlierChat(item))
    }
  }

  /** Loads the chat again to look for them. Sends nothing. */
  checkDeliveries(this: ChatThread) {
    // Offline, the chat loads in full once it's back.
    this.forcesFullOpen = true
    if (!this.isAttached || !this.context.link()) return
    const stored = this.storedSessionId
    this.detach()
    this.open(stored ?? undefined)
  }

  /** Whether the chat as just loaded stops at a message of yours, or at work with no answer after it. */
  noteMissingReply(this: ChatThread, opened: Opened) {
    this.missingReplyAfter = opened.running || opened.historyOmitted ? null : unanswered(this.state, opened.history)
  }
}

/** The last item of a turn you started that has no reply; `null` when it was answered, stopped or wasn't yours. */
function unanswered(state: ThreadState, history: readonly HistoryMessage[]): number | null {
  // A Bot that chose to say nothing answered: its row is there, though the chat doesn't show it.
  const last = history.findLast((message) => message.role === 'user' || message.role === 'tool' || message.role === 'assistant')
  if (!last || (last.role === 'assistant' && (last.text ?? '').trim() !== '')) return null
  const items = state.items.filter((item) => item.content.kind !== 'background')
  const newest = items.at(-1)
  if (!newest || (newest.content.kind !== 'user' && newest.content.kind !== 'activity')) return null
  const starter = items.findLast((item) => !['activity', 'assistant', 'progress', 'approvals'].includes(item.content.kind))
  return starter?.content.kind === 'user' ? newest.id : null
}
