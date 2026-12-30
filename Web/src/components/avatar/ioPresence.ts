import { useEffect, useState } from 'react'
import type { IoState } from '@/components/avatar/IoStone'
import type { LinkState } from '@/gateway/linkStatus'
import type { ChatThread } from '@/model/chat/ChatThread'
import type { ThreadState } from '@/model/chat/threadState'
import type { Activity, Contact } from '@/model/contact'

/** A session's backend can also be the default profile. It is never a Bot identity. */
export function usesIo(contact: Pick<Contact, 'kind' | 'id' | 'details' | 'shape' | 'tint' | 'picture'>) {
  return contact.kind === 'agent' && contact.id === 'default' &&
    (!contact.details || contact.details.profile === 'default') && !contact.shape && !contact.tint && !contact.picture?.isPhoto
}

export const ioLabels: Record<IoState, string> = {
  ready: 'Ready', thinking: 'Thinking', working: 'Working', 'needs-approval': 'Waiting for your decision',
  done: 'Reply complete', disconnected: 'Disconnected', failed: 'Couldn’t finish', stopped: 'Stopped'
}

const acknowledgement = 1400

/** Only examine the current turn, including overlapping calls with a later steer or notice. */
function usingTools(state: ThreadState) {
  if (state.live.helpers.some(helper => helper.status === 'running')) return true
  for (let i = state.items.length - 1; i >= state.turnStartIndex; i--) {
    const content = state.items[i].content
    if (content.kind === 'activity' && content.steps.some(step => step.state === 'running')) return true
  }
  return false
}

export function ioPresence(thread: ChatThread | null, activity: Activity, link: LinkState, now = Date.now()): IoState {
  if (link.applies && (!link.isOnline || !link.hasNetwork)) return 'disconnected'
  if (thread?.needsYou || activity === 'needsYou') return 'needs-approval'
  if (thread?.phase === 'failed') return 'failed'
  if (thread?.stopping) return 'stopped'
  if (thread?.state.isRunning) return usingTools(thread.state) ? 'working' : 'thinking'
  if (thread?.state.failure) return thread.state.failure.reason.kind === 'stopped' ? 'stopped' : 'failed'
  if (thread?.isBusy || activity === 'working') return 'working'
  const at = thread?.state.confirmedReplyAt
  return at != null && now >= at && now - at < acknowledgement ? 'done' : 'ready'
}

/** One timeout for a verified reply, never one per streamed token. */
export function useIoPresence(thread: ChatThread | null, activity: Activity, link: LinkState): IoState {
  const [, redraw] = useState(0)
  const state = ioPresence(thread, activity, link)
  const at = thread?.state.confirmedReplyAt
  useEffect(() => {
    if (state !== 'done' || !at) return
    const timer = setTimeout(() => redraw(value => value + 1), Math.max(0, at + acknowledgement - Date.now()))
    return () => clearTimeout(timer)
  }, [at, state])
  return state
}
