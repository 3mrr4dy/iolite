/**
 * Port of HermesKit/Routines/InboxChat.swift: one Inbox result, open to read and to reply to.
 * Reading doesn't attach: the run's messages come from its stored session. The first reply attaches
 * to that session and carries the run on as a chat, as Hermes's own apps do: Hermes turns a finished
 * run into an ordinary chat on its first message. The reply streams here; the Bot's own chat isn't
 * touched. Approvals the reply asks for aren't shown here; another app can answer them.
 *
 * Web only: your words are kept here and in this browser (`replyKeeps.ts`), not in the sheet, until the
 * gateway has them. A reply it turned down goes back in the box. One it never answered for may have
 * arrived, so it's never sent again by itself: its submission ID is looked for in the run (as
 * `threadRecovery.ts` does), in this page or after a reload.
 */
import type { GatewayEvent } from '@vendor/hermes/gateway-events'
import { GatewayRPCError } from '@/gateway/channel'
import { describeError, isTimeout } from '@/gateway/errors'
import { at, field, rows, str, uuid } from '@/gateway/json'
import type { Opened } from '@/model/chat/botChat'
import type { HistoryMessage } from '@/model/chat/transcriptItem'
import { linkWent } from '@/model/chat/threadOutbox'
import { ThreadState } from '@/model/chat/threadState'
import { Observable } from '@/model/observable'
import { Disconnected } from '@/model/profile/http'
import { type InboxBackend, type InboxResult, resultId } from '@/model/routines/inbox'
import { type KeptWords, ReplyKeeps } from '@/model/routines/replyKeeps'

export type InboxChatPhase = 'loading' | 'ready' | 'failed'

/** A reply that isn't in the run as far as this page knows. */
export interface UndeliveredReply {
  /** Its submission ID, which the gateway's own copy carries. */
  id: string
  text: string
  /** Why the gateway turned it down; absent when it never answered, so it may have it. */
  failure?: string
}

/** Events kept while attaching: a turn can end before its session is known here. */
const earlyEventLimit = 256

/** The reply surely didn't arrive: nothing was connected, or the gateway said no. An internal error says neither. */
const wasRefused = (error: unknown) => error instanceof Disconnected || (error instanceof GatewayRPCError && error.code !== -32603 && !isTimeout(error))

const unkept = 'This reply wasn’t sent. Allow local storage or free up space, then try again.'

export class InboxChat extends Observable {
  state = new ThreadState()
  phase: InboxChatPhase = 'loading'
  failure: string | null = null
  /** Why the last reply didn't go, until the next one. */
  problem: string | null = null
  /** What you're writing. */
  draft = ''
  undelivered: UndeliveredReply[] = []
  /** The browser couldn't keep what you've written here: it goes with the page. */
  isUnsaved = false
  /** Attaching or sending a reply. */
  isSending = false
  /** Attaching again, to catch up with the run. Sends nothing. */
  isReloading = false
  /** The live session once a reply attached to it. */
  sessionId: string | null = null

  /** What's shown may be behind the gateway, until the run loads again. */
  private retryId: string | undefined
  private isBehind = false
  private isClosed = false
  private isAbandoned = false
  /** The reply on its way: whether the gateway was asked yet, and whether an event named it. */
  private sending: { id: string; draft: string; asked: boolean; arrived: boolean } | null = null
  private early: GatewayEvent[] | null = null

  constructor(
    public result: InboxResult,
    private readonly backend: InboxBackend,
    private readonly keeps = new ReplyKeeps(null)
  ) {
    super()
    const { draft, retryId, undelivered } = keeps.read(resultId(result))
    this.draft = draft
    this.retryId = retryId
    this.undelivered = undelivered
  }

  /** Whether a reply can go: the run has ended, and nothing is running in it now. */
  get canReply(): boolean {
    return !this.result.running && this.phase === 'ready' && !this.state.isRunning && !this.isSending && !this.isReloading
  }

  /** It holds words of yours the gateway may not have, so closing it mustn't lose it. */
  get hasUnsentWords(): boolean {
    return this.isSending || this.draft.trim() !== '' || this.undelivered.length > 0
  }

  /** Whether a reply of yours may have arrived. */
  private get isUnsure(): boolean {
    return !!this.retryId || this.undelivered.some((item) => item.failure === undefined)
  }

  /** What this browser keeps: a page that goes away mid-send leaves the reply as it was then. */
  private get words(): KeptWords {
    const { draft, undelivered, sending } = this
    const box = this.retryId ? { draft, retryId: this.retryId } : { draft }
    if (!sending || sending.arrived) return { ...box, undelivered }
    const text = sending.draft.trim()
    if (sending.asked) return { ...box, undelivered: [...undelivered, { id: sending.id, text }] }
    if (draft.trim() === '') return { ...box, draft: sending.draft, undelivered }
    return { draft, undelivered: [...undelivered, { id: sending.id, text, failure: 'This reply wasn’t sent: iolite closed first.' }] }
  }

  /** After `abandon` what's kept belongs to the next sign-in, or is gone. */
  private keep() {
    if (!this.isAbandoned) this.isUnsaved = !this.keeps.save(resultId(this.result), this.words)
  }

  /** Reads the run's messages, and looks for replies of yours in them. While a reply is attached, its live state wins. */
  async load() {
    const isLive = () => this.sessionId !== null || this.isSending || this.isReloading
    if (isLive()) return
    try {
      const history = await this.backend.messages(this.result)
      if (isLive()) return
      this.state = ThreadState.fromHistory(history, this.result.running)
      this.phase = 'ready'
      this.failure = null
      // One found just now may still be being answered, which only attaching shows.
      if (this.arrivedIn(history)) this.isBehind = true
    } catch (error) {
      if (this.phase !== 'ready') {
        this.phase = 'failed'
        this.failure = describeError(error)
      }
      this.changed()
      return
    }
    this.changed()
    if (this.isBehind) await this.follow()
  }

  /** Attaches once to catch up with the run, and stays only while it's being answered. */
  private async follow() {
    await this.reload()
    if (!this.isBehind && !this.isSending && !this.state.isRunning && !this.isUnsure) this.release()
  }

  write(text: string) {
    if (this.draft.trim() !== text.trim()) this.retryId = undefined
    this.draft = text
    this.keep()
    this.changed()
  }

  /** Sends what you wrote. */
  async send() {
    if (!this.canReply || this.draft.trim() === '') return
    const text = this.draft
    this.draft = ''
    await this.reply(text)
  }

  /** Replies in the run's session, attaching to it first. */
  async reply(draft: string) {
    const text = draft.trim()
    if (!this.canReply || text === '') return
    const retry = this.retryId
    const id = retry ?? uuid()
    let bubble: number | null = null
    let linkGone = false
    this.isSending = true
    this.sending = { id, draft, asked: false, arrived: false }
    this.keep()
    this.problem = null
    this.changed()
    try {
      if (this.sessionId === null) {
        const opened = await this.attach()
        if (this.isAbandoned) return
        if (this.sending.arrived) return
        if (opened.running) return this.giveBack(id, draft, 'It’s still running. Reply when it’s done.')
      }
      const session = this.sessionId!
      // Kept before the gateway is asked: a page gone by the time it answers still has the ID to look for.
      this.retryId = undefined
      this.sending.asked = true
      this.keep()
      // Else a reload would offer it as never sent.
      if (this.isUnsaved && !this.keeps.isPageOnly(resultId(this.result))) {
        if (!this.draft.trim()) this.retryId = retry
        return this.giveBack(id, draft, unkept)
      }
      this.state.sendLocally(text)
      bubble = this.state.items.at(-1)!.id
      this.changed()
      const answer = await this.backend.submit(text, session, id)
      // A receipt for an earlier submission may come with no further events.
      if (retry && answer === null) this.isBehind = true
      // The demo's answer; a gateway's arrives as events.
      if (answer !== null) this.state.apply({ type: 'message.complete', session_id: session, payload: { text: answer } } as GatewayEvent)
    } catch (error) {
      if (this.isAbandoned) return
      // Nothing was asked of the gateway yet, or it said no.
      if (bubble === null || wasRefused(error)) {
        if (bubble !== null) this.takeOut(bubble)
        this.giveBack(id, draft, `Couldn’t send: ${describeError(error)}`)
        return
      }
      if (!this.sending.arrived) {
        this.takeOut(bubble)
        this.undelivered = [...this.undelivered, { id, text }]
      }
      // With the link gone, the run loads again when it's back (`detached`).
      linkGone = linkWent(error)
      this.isBehind = true
    } finally {
      this.sending = null
      this.isSending = false
      this.keep()
      if (this.isClosed) this.release()
      else if (this.isBehind && !linkGone) void this.reload()
      this.changed()
    }
  }

  /** In the box again, or beside what you've written since. */
  private giveBack(id: string, text: string, why: string) {
    if (this.draft.trim() === '') {
      this.draft = text
      this.problem = why
    } else this.undelivered = [...this.undelivered, { id, text: text.trim(), failure: why }]
  }

  private takeOut(itemId: number) {
    this.state.endTurnLocally()
    this.state.items = this.state.items.filter((item) => item.id !== itemId)
  }

  // MARK: - Replies the gateway may not have

  /** Puts it before what you're writing, for you to send. */
  putBack(id: string) {
    const item = this.undelivered.find((other) => other.id === id)
    if (!item) return
    this.retryId = this.draft.trim() === '' && item.failure === undefined ? id : undefined
    this.draft = this.draft.trim() === '' ? item.text : `${item.text}\n\n${this.draft}`
    this.dismiss(id)
  }

  dismiss(id: string) {
    this.undelivered = this.undelivered.filter((item) => item.id !== id)
    this.keep()
    this.changed()
  }

  /** Looks for them in the run, then in its queue, which only attaching shows. Sends nothing. */
  async check() {
    await this.load()
    if (!this.isUnsure) return
    this.isBehind = true
    await this.reload()
  }

  // MARK: - The live session

  /** Attaches to the run's session and takes its transcript, then what happened since. */
  private async attach(): Promise<Opened> {
    const before = this.sessionId
    const early: GatewayEvent[] = []
    this.early = early
    // Events wait for the transcript, which replaces what they'd change.
    this.sessionId = null
    let opened: Opened
    try {
      opened = await this.backend.attach(this.result)
    } catch (error) {
      this.early = null
      this.sessionId = before
      for (const event of early) if (event.session_id === before) this.apply(event)
      throw error
    }
    this.early = null
    this.sessionId = opened.sessionId
    if (this.isAbandoned) {
      this.release()
      return opened
    }
    this.state = ThreadState.fromHistory(opened.history, opened.running, opened.inflight)
    this.phase = 'ready'
    this.failure = null
    this.isBehind = false
    this.arrivedIn(opened.history)
    this.arrived(rows(field(opened.queue, 'pending')).map((row) => str(field(row, 'input_id'))))
    for (const event of early) {
      // The transcript already has those up to its own place.
      if (event.session_id === opened.sessionId && (opened.lastSequence === null || (event.seq ?? 0) > opened.lastSequence)) this.apply(event)
    }
    return opened
  }

  private async reload() {
    if (this.isSending || this.isReloading || this.isClosed || this.isAbandoned) return
    this.isReloading = true
    this.changed()
    try {
      await this.attach()
      this.problem = null
    } catch (error) {
      // Still cut off: again once the link is back.
      if (!linkWent(error)) {
        this.state.endTurnLocally()
        this.problem = `Couldn’t load this run again: ${describeError(error)} Close it and open it again.`
      }
    } finally {
      this.isReloading = false
      if (this.isClosed) this.release()
      this.changed()
    }
  }

  private arrivedIn(history: HistoryMessage[]): boolean {
    return this.arrived(history.map((message) => (message.role === 'user' ? message.submissionId : undefined)))
  }

  /** The gateway has these. Returns whether one was yours to settle. */
  private arrived(ids: Array<string | undefined>): boolean {
    const known = new Set(ids)
    const isHere = this.sending !== null && !this.sending.arrived && known.has(this.sending.id)
    const waiting = this.undelivered.filter((item) => !known.has(item.id))
    const inBox = this.retryId && known.has(this.retryId)
    if (!isHere && !inBox && waiting.length === this.undelivered.length) return false
    if (inBox) {
      this.retryId = undefined
      this.draft = ''
    }
    if (isHere) this.sending!.arrived = true
    this.undelivered = waiting
    this.keep()
    return true
  }

  /** Keeps an event that came while attaching. */
  hold(event: GatewayEvent) {
    if (!this.early || event.seq === undefined) return
    this.early.push(event)
    if (this.early.length > earlyEventLimit) this.early.shift()
  }

  apply(event: GatewayEvent) {
    const payload: unknown = event.payload
    this.arrived([str(field(payload, 'submission_id')), str(field(payload, 'user_submission_id')), str(at(payload, 'persisted_turn', 'submission_id'))])
    this.state.apply(event)
    this.changed()
  }

  /** A new link: the session has to attach again. At once when an answer was on its way or a reply went unheard, else with the next reply. */
  detached() {
    if (this.sessionId === null && !this.isBehind) {
      // Opened without a link: reading is enough to look for it.
      if (this.isUnsure) void this.load()
      return
    }
    this.sessionId = null
    if (this.state.isRunning || this.isUnsure) this.isBehind = true
    if (this.isBehind) void this.reload()
    this.changed()
  }

  /** Lets go of its session. A reply on its way still goes, and what comes of it is kept for `reopen`. */
  close() {
    this.isClosed = true
    if (!this.isSending && !this.isReloading) this.release()
  }

  /** The sheet reads the run again (`load`), which looks for replies still in doubt. */
  reopen() {
    this.isClosed = false
  }

  /** Its Bot goes by another name on the gateway now. */
  rename(profile: string) {
    this.result = { ...this.result, profile }
    this.keep()
    this.changed()
  }

  /** Signed out, or another gateway: nothing more goes from here. */
  abandon() {
    this.isAbandoned = true
    this.close()
  }

  private release() {
    const session = this.sessionId
    if (session === null) return
    this.sessionId = null
    if (this.state.isRunning) this.state.endTurnLocally()
    void this.backend.detach(session)
  }
}
