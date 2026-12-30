import { useEffect, useState } from 'react'
import type { IoState } from '@/components/avatar/IoStone'
import { type LinkState, linkNoteDelayMs, quietLink } from '@/gateway/linkStatus'
import type { ChatThread } from '@/model/chat/ChatThread'
import type { ThreadState } from '@/model/chat/threadState'
import type { Activity, Contact } from '@/model/contact'

/** A session's backend can also be the default profile. It is never a Bot identity. */
export function usesIo(contact: Pick<Contact, 'kind' | 'id' | 'details' | 'shape' | 'tint' | 'picture'>) {
  return contact.kind === 'agent' && contact.id === 'default' &&
    (!contact.details || contact.details.profile === 'default') && !contact.shape && !contact.tint && !contact.picture?.isPhoto
}

const labels: Record<IoState, string> = {
  ready: 'Ready', thinking: 'Thinking', working: 'Working', 'needs-approval': 'Waiting for your decision',
  done: 'Reply complete', disconnected: 'Disconnected', failed: 'Couldn’t finish', stopping: 'Stopping', stopped: 'Stopped'
}

/** The expression in words. A lost link says whether it's coming back, as the line under the name does. */
export function ioLabel(state: IoState, link: LinkState = quietLink): string {
  if (state !== 'disconnected' || !link.applies) return labels[state]
  if (!link.hasNetwork) return 'No network'
  return link.kind === 'connecting' ? 'Connecting' : labels.disconnected
}

const acknowledgement = 1400

/** Only examine the current turn, including overlapping calls with a later steer or notice. */
function usingTools(state: ThreadState) {
  if (state.live.helpers.some(helper => helper.status === 'running')) return true
  for (let i = state.items.length - 1; i >= state.turnStartIndex; i--) {
    const content = state.items[i].content
    if (content.kind === 'botAsk' && content.ask.state === 'running') return true
    if (content.kind === 'activity' && content.steps.some(step => step.state === 'running')) return true
  }
  return false
}

const isDown = (link: LinkState) => link.applies && (!link.isOnline || !link.hasNetwork)

export function ioPresence(thread: ChatThread | null, activity: Activity, link: LinkState, now = Date.now()): IoState {
  if (isDown(link)) return 'disconnected'
  if (thread?.needsYou || activity === 'needsYou') return 'needs-approval'
  if (thread?.phase === 'failed') return 'failed'
  // Asked for, not confirmed: Hermes may still refuse, or finish first.
  if (thread?.stopping) return 'stopping'
  if (thread?.state.isRunning) return usingTools(thread.state) ? 'working' : 'thinking'
  if (thread?.state.failure) return thread.state.failure.reason.kind === 'stopped' ? 'stopped' : 'failed'
  if (thread?.isBusy || activity === 'working') return 'working'
  const at = thread?.state.confirmedReplyAt
  return at != null && now >= at && now - at < acknowledgement ? 'done' : 'ready'
}

/** How much longer a link lost at `since` stays unsaid, in ms. */
const holdLeft = (since: number | null) => since === null ? linkNoteDelayMs : linkNoteDelayMs - (Date.now() - since)

/** `link` once it has been down as long as the line under the name waits: a start or a quick reconnect never greys the face. */
function useHeldLink(link: LinkState): LinkState {
  const down = isDown(link)
  const [held, setHeld] = useState(() => down && holdLeft(link.offlineSince) <= 0)
  const since = link.offlineSince
  useEffect(() => {
    if (!down) return setHeld(false)
    const left = holdLeft(since)
    if (left <= 0) return setHeld(true)
    const timer = setTimeout(() => setHeld(true), left)
    return () => clearTimeout(timer)
  }, [down, since])
  return down && !held ? quietLink : link
}

/** One timeout for a verified reply, never one per streamed token. */
export function useIoPresence(thread: ChatThread | null, activity: Activity, link: LinkState): IoState {
  const [, redraw] = useState(0)
  const state = ioPresence(thread, activity, useHeldLink(link))
  const at = thread?.state.confirmedReplyAt
  useEffect(() => {
    if (state !== 'done' || !at) return
    const timer = setTimeout(() => redraw(value => value + 1), Math.max(0, at + acknowledgement - Date.now()))
    return () => clearTimeout(timer)
  }, [at, state])
  return state
}
