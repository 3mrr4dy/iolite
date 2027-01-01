import type { Opened } from '@/model/chat/botChat'
import type { HistoryMessage } from '@/model/chat/transcriptItem'
import { type InboxBackend, type InboxResult, RoutineInbox } from '@/model/routines/inbox'
import type { InboxChat } from '@/model/routines/inboxChat'
import { ReplyKeeps, routineRepliesKey } from '@/model/routines/replyKeeps'

export const result = (sessionId: string, profile = 'atlas'): InboxResult => ({
  profile, sessionId, routineId: 'papers', routineName: 'Papers', delivered: 1, preview: '', unread: false, running: false
})
export const run: HistoryMessage[] = [{ role: 'assistant', text: 'Two papers', reactions: [] }]
export const said = (text: string, submissionId?: string): HistoryMessage => ({ role: 'user', text, submissionId, reactions: [] })
export const opened = (sessionId: string, more: Partial<Opened> = {}): Opened => ({
  sessionId, storedId: sessionId, history: run, running: false, historyOmitted: false, inflight: null, openRequests: [], info: null,
  todoState: null, pendingConnection: null, replayEpoch: null, lastSequence: null, queue: null, ...more
})
export const held = <T,>() => {
  let resolve!: (value: T) => void
  let reject!: (error: unknown) => void
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}
export const shown = (chat: InboxChat) => chat.state.items.map((item) => 'text' in item.content && item.content.text)
export const settle = () => new Promise((resolve) => setTimeout(resolve, 0))
export const timedOut = () => new Error('request timed out after 30s: prompt.submit')

class FakeInbox implements InboxBackend {
  sent: Array<{ text: string; session: string; id: string }> = []
  attaches = 0
  detached: string[] = []
  stored: Record<string, HistoryMessage[]> = {}
  attaching: (result: InboxResult) => Promise<Opened> = async (item) => opened(item.sessionId)
  submitting: () => Promise<string | null> = async () => null
  async list() { return [] }
  async mark() {}
  async messages(item: InboxResult) { return this.stored[item.sessionId] ?? run }
  attach(item: InboxResult) { this.attaches++; return this.attaching(item) }
  submit(text: string, session: string, id: string) { this.sent.push({ text, session, id }); return this.submitting() }
  async detach(session: string) { this.detached.push(session) }
}

export const page = (gateway: string | null = 'work', backend = new FakeInbox()) => {
  const inbox = new RoutineInbox(backend, new ReplyKeeps(gateway))
  const open = async (sessionId: string, profile?: string) => {
    const chat = inbox.open(result(sessionId, profile))
    await chat.load()
    return chat
  }
  return { backend, inbox, open }
}
export const onDisk = (gateway = 'work') => window.localStorage.getItem('usualbot.' + routineRepliesKey(gateway))
/** Sends `text` to run `a` from a page that goes away before the gateway answers. Returns its submission ID. */
export const leaveMidSubmit = async (text = 'Book it') => {
  const { backend, open } = page()
  backend.submitting = () => new Promise(() => {})
  const chat = await open('a')
  chat.write(text)
  void chat.send()
  await settle()
  return backend.sent[0]!.id
}
