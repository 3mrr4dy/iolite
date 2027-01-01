/**
 * New session is a page to write on, not a session: one per profile, its words kept as a draft. Only
 * sending the first message makes the session on the gateway, so looking, typing or leaving makes none.
 */
import { GatewayRPCError } from '@/gateway/channel'
import { isObject, uuid } from '@/gateway/json'
import { local } from '@/lib/storage'
import { leftOutNotice } from '@/model/chat/slashCommand'
import { isTemporary } from '@/model/chat/threadOutbox'
import { sessionContact, startDraftKey, StartUsed, workspaceOf } from '@/model/chat/workspace'
import type { DraftEntry } from '@/model/drafts'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'

/** What's written for `profile`'s next session. */
export function newSessionDraft(gateway: GatewayModel, profile = workspaceOf(gateway).newProfile): DraftEntry {
  return gateway.drafts.entry(startDraftKey(profile))
}

const startsKey = (gateway: string) => 'sessionStarts.' + gateway
GatewayStore.onWipe((gateway) => local.set(startsKey(gateway), null))

/**
 * Each profile's start that hasn't succeeded yet. A session can be made and its answer lost, or the
 * page closed before it came: trying again with the same key gets that one, not another. Kept in this
 * browser before the gateway is asked, with nothing of the message.
 */
class Starts {
  private readonly keys = new Map<string, string>()
  /** From before a reload. */
  private readonly restored = new Set<string>()

  /** `gatewayId` `null` keeps them only while the page is open, as the demo does. */
  constructor(private readonly gatewayId: string | null) {
    const saved = gatewayId === null ? null : local.getJSON<unknown>(startsKey(gatewayId), null)
    if (!isObject(saved)) return
    for (const [profile, key] of Object.entries(saved)) {
      if (typeof key !== 'string') continue
      this.keys.set(profile, key)
      this.restored.add(profile)
    }
  }

  /** The key for `profile`'s next try, and whether an earlier one went with it. */
  next(profile: string): { key: string; again: boolean } {
    const earlier = this.keys.get(profile)
    if (earlier !== undefined) return { key: earlier, again: true }
    const key = 'usual-bot-start-' + uuid().toLowerCase()
    this.keys.set(profile, key)
    this.save()
    return { key, again: false }
  }

  done(profile: string) {
    this.restored.delete(profile)
    if (this.keys.delete(profile)) this.save()
  }

  /**
   * Asking with this key again can't work: the session it made is gone, or the gateway turns the key
   * down after a reload too, which has to be a way out.
   */
  isSpent(profile: string, failure: unknown): boolean {
    if (!(failure instanceof GatewayRPCError)) return false
    return failure.reason === 'not_found' || (this.restored.has(profile) && !isTemporary(failure))
  }

  private save() {
    if (this.gatewayId !== null) local.setJSON(startsKey(this.gatewayId), this.keys.size ? Object.fromEntries(this.keys) : undefined)
  }
}

const starts = new WeakMap<GatewayModel, Starts>()

/** From the press until the draft is dealt with: `creating` ends a step before that. */
const sending = new WeakSet<GatewayModel>()

/** The first message when it's more than the draft's words. */
export interface FirstMessage {
  /** Whose session it is, as it was when you pressed Send: the choice can change before this runs. The one picked now without it. */
  profile?: string
  /** The draft's words at that press. What's written after it stays in the draft. */
  words?: string
  /** The whole message, with the notes on a picture or a voice note's words. The draft's own text without it. */
  message?: string
  /** Files go with it, so it can be without words. */
  hasFiles?: boolean
  /** Takes the message to the session once it's made, in place of sending it here. `words` are the draft's. */
  deliver?: (id: string, message: string, words: string) => void
}

/**
 * Sends the draft as a new session's first message, wherever you've gone by the time it's made.
 * `null`: there was nothing to send, or one is already starting. The draft goes only once the session
 * has its words.
 */
export async function sendFirstMessage(gateway: GatewayModel, first: FirstMessage = {}): Promise<{ id: string } | { problem: string } | null> {
  if (sending.has(gateway)) return null
  sending.add(gateway)
  try {
    return await sendDraft(gateway, first)
  } finally {
    sending.delete(gateway)
  }
}

async function sendDraft(gateway: GatewayModel, { profile = workspaceOf(gateway).newProfile, words = newSessionDraft(gateway, profile).text, message, hasFiles = false, deliver }: FirstMessage): Promise<{ id: string } | { problem: string } | null> {
  const workspace = workspaceOf(gateway)
  const draft = newSessionDraft(gateway, profile)
  const first = message ?? words
  if ((!first.trim() && !hasFiles) || workspace.creating) return null
  // A command that sends nothing would leave its session empty.
  const notice = leftOutNotice(first.trim())
  if (notice) return { problem: workspace.refuseStart(notice) }

  const kept = starts.get(gateway) ?? new Starts(gateway.isDemo ? null : gateway.id)
  starts.set(gateway, kept)
  let id = await workspace.create(profile, kept.next(profile))
  if (id === null && workspace.createFailure instanceof StartUsed) {
    kept.done(profile)
    id = await workspace.create(profile, kept.next(profile))
  }
  if (id === null) {
    if (kept.isSpent(profile, workspace.createFailure)) kept.done(profile)
    return { problem: workspace.createError ?? 'Couldn’t start the session. Try again.' }
  }
  kept.done(profile)
  const contact = sessionContact(id)
  const thread = gateway.thread(contact)
  if (deliver) deliver(id, first, words)
  else if (thread.canSend) thread.send(first)
  else gateway.drafts.setText(contact, first)
  if (draft.text === words) draft.setText('')
  gateway.drafts.save()
  return { id }
}
