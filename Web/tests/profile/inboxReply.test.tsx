// @vitest-environment jsdom
/** A reply to a routine's result: kept until the gateway has it, and never sent twice by itself. */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import type { GatewayEvent } from '@vendor/hermes/gateway-events'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { GatewayRPCError } from '@/gateway/channel'
import { errorWords } from '@/gateway/errors'
import type { Opened } from '@/model/chat/botChat'
import type { HistoryMessage } from '@/model/chat/transcriptItem'
import { GatewayInbox, type InboxBackend, type InboxResult, RoutineInbox } from '@/model/routines/inbox'
import { ReplyKeeps } from '@/model/routines/replyKeeps'
import type { Link } from '@/gateway/link'

vi.hoisted(() => {
  window.matchMedia = ((query: string) => ({ matches: false, media: query, addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})
// A message needs the whole shell round it; here its words are enough.
vi.mock('@/features/thread/ItemView', () => ({ ItemView: ({ item }: { item: { content: { text?: string } } }) => <p>{item.content.text}</p> }))
const { InboxResultSheet } = await import('@/features/routines/InboxView')
const { TooltipProvider } = await import('@/components/ui/tooltip')

const result = (sessionId: string): InboxResult => ({
  profile: 'atlas', sessionId, routineId: 'papers', routineName: `Papers ${sessionId}`, delivered: 1_796_713_200_000, preview: 'Two', unread: false, running: false
})
const run: HistoryMessage[] = [{ role: 'user', text: 'Find papers', reactions: [] }, { role: 'assistant', text: 'Two papers', reactions: [] }]
const said = (text: string, submissionId?: string): HistoryMessage => ({ role: 'user', text, submissionId, reactions: [] })
const answered = (text: string): HistoryMessage => ({ role: 'assistant', text, reactions: [] })
const opened = (sessionId: string, more: Partial<Opened> = {}): Opened => ({
  sessionId, storedId: sessionId, history: run, running: false, historyOmitted: false, inflight: null, openRequests: [], info: null,
  todoState: null, pendingConnection: null, replayEpoch: null, lastSequence: null, queue: null, ...more
})
const event = (type: string, session: string, payload: unknown = {}, seq = 1) => ({ type, session_id: session, seq, payload }) as unknown as GatewayEvent
const dropped = () => new Error(errorWords.disconnected)

class FakeInbox implements InboxBackend {
  sent: Array<{ text: string; session: string; id: string }> = []
  detached: string[] = []
  attaches = 0
  attaching: (result: InboxResult) => Promise<Opened> = async (item) => opened(item.sessionId)
  submitting: () => Promise<string | null> = async () => null
  async list() { return [] }
  async mark() {}
  async messages() { return run }
  attach(item: InboxResult) { this.attaches++; return this.attaching(item) }
  submit(text: string, session: string, id: string) { this.sent.push({ text, session, id }); return this.submitting() }
  async detach(session: string) { this.detached.push(session) }
}

let backend: FakeInbox
let inbox: RoutineInbox
let root: Root
const settle = () => act(async () => { await new Promise((resolve) => setTimeout(resolve, 0)) })
const box = () => document.querySelector<HTMLTextAreaElement>('textarea')!
const page = () => document.body.textContent ?? ''
const press = async (name: string) => {
  await act(async () => [...document.querySelectorAll('button')].find((item) => (item.getAttribute('aria-label') ?? item.textContent) === name)!.click())
  await settle()
}
const type = (text: string) => act(async () => {
  Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(box(), text)
  box().dispatchEvent(new Event('input', { bubbles: true }))
})
/** Opens `sessionId` as the page does, one sheet for each result. */
const open = async (sessionId: string) => {
  const chat = inbox.open(result(sessionId))
  await act(async () => root.render(<TooltipProvider><InboxResultSheet key={sessionId} chat={chat} agentName="Atlas" online done={() => {}} /></TooltipProvider>))
  await settle()
  return chat
}
const held = <T,>() => {
  let resolve!: (value: T) => void
  let reject!: (error: unknown) => void
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  root = createRoot(document.body.appendChild(document.createElement('div')))
  backend = new FakeInbox()
  inbox = new RoutineInbox(backend)
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
  vi.unstubAllGlobals()
})

describe('a reply that goes', () => {
  it('empties the box, sends once and shows the answer as it comes', async () => {
    const chat = await open('a')
    await type('Tell me more')
    await press('Send')
    expect(box().value).toBe('')
    expect(backend.sent).toMatchObject([{ text: 'Tell me more', session: 'a' }])
    await act(async () => {
      expect(inbox.route(event('message.start', 'a'))).toBe(true)
      inbox.route(event('message.complete', 'a', { text: 'Here it is' }, 2))
    })
    expect(page()).toContain('Here it is')
    expect(chat.undelivered).toEqual([])
    expect(chat.problem).toBeNull()
  })

  it('carries its submission ID to the gateway', async () => {
    const request = vi.fn(async () => ({}))
    await new GatewayInbox(() => ({ request }) as unknown as Link, () => null).submit('Hi', 's', 'mine')
    expect(request).toHaveBeenCalledWith('prompt.submit', { session_id: 's', text: 'Hi', submission_id: 'mine' })
  })
})

describe('a reply that surely didn’t go', () => {
  it('is back in the box when nothing was sent', async () => {
    backend.attaching = async () => { throw dropped() }
    await open('a')
    await type('  my long reply\n')
    await press('Send')
    expect(box().value).toBe('  my long reply\n')
    expect(page()).toContain(`Couldn’t send: ${errorWords.disconnected}`)
    expect(backend.sent).toEqual([])
  })

  it('is back in the box when the run turns out to be going', async () => {
    backend.attaching = async () => opened('a', { running: true })
    await open('a')
    await type('my long reply')
    await press('Send')
    expect(box().value).toBe('my long reply')
    expect(page()).toContain('It’s still running')
    expect(backend.sent).toEqual([])
  })

  it('leaves the run, and is back in the box, when the gateway says no', async () => {
    backend.submitting = async () => { throw new GatewayRPCError(4029, 'Too many messages are waiting.', 'queue_full') }
    const chat = await open('a')
    await type('my long reply')
    await press('Send')
    expect(box().value).toBe('my long reply')
    expect(chat.state.items.map((item) => 'text' in item.content && item.content.text)).toEqual(['Find papers', 'Two papers'])
    expect(chat.undelivered).toEqual([])
  })

  it('waits beside newer words instead of replacing them', async () => {
    const submit = held<string | null>()
    backend.submitting = () => submit.promise
    const chat = await open('a')
    await type('older')
    await press('Send')
    act(() => chat.write('newer'))
    submit.reject(new GatewayRPCError(4029, 'No room.', 'queue_full'))
    await settle()
    expect(box().value).toBe('newer')
    expect(page()).toContain('older')
    await press('Put in Message Box')
    expect(box().value).toBe('older\n\nnewer')
    expect(chat.undelivered).toEqual([])
    expect(backend.sent).toHaveLength(1)
  })
})

describe('words this browser can’t keep', () => {
  it('say so, and only then', async () => {
    window.localStorage.clear()
    inbox = new RoutineInbox(backend, new ReplyKeeps('work'))
    await open('a')
    await type('kept')
    expect(page()).not.toContain('Not saved')
    const full = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('full') })
    await type('kept no more')
    expect(page()).toContain('Not saved')
    await press('Send')
    expect(box().value).toBe('kept no more')
    expect(page()).toContain('This reply wasn’t sent')
    full.mockRestore()
    await type('')
    expect(page()).not.toContain('Not saved')
  })
})

describe('another result opened meanwhile', () => {
  it('never gets the first one’s words, which wait for the first', async () => {
    const attach = held<Opened>()
    backend.attaching = (item) => (item.sessionId === 'a' ? attach.promise : Promise.resolve(opened(item.sessionId)))
    await open('a')
    await type('for the first')
    await press('Send')
    const second = await open('b')
    await type('for the second')
    attach.reject(dropped())
    await settle()
    expect(box().value).toBe('for the second')
    expect(second.problem).toBeNull()
    await open('a')
    expect(box().value).toBe('for the first')
    await open('b')
    expect(box().value).toBe('for the second')
  })

  it('sends a reply already on its way, to its own run, then lets go of it', async () => {
    const attach = held<Opened>()
    backend.attaching = () => attach.promise
    await open('a')
    await type('for the first')
    await press('Send')
    await open('b')
    attach.resolve(opened('a'))
    await settle()
    expect(backend.sent).toMatchObject([{ text: 'for the first', session: 'a' }])
    expect(backend.detached).toEqual(['a'])
    expect(page()).not.toContain('for the first')
  })

  it('forgets everything on signing out, and sends nothing more', async () => {
    const attach = held<Opened>()
    backend.attaching = () => attach.promise
    await open('a')
    await type('private')
    await press('Send')
    inbox.clear()
    attach.resolve(opened('a'))
    await settle()
    expect(backend.sent).toEqual([])
    expect(backend.detached).toEqual(['a'])
    expect((await open('a')).draft).toBe('')
  })
})

describe('a reply the gateway never answered for', () => {
  it('goes from the page once the run shows it arrived, without sending again', async () => {
    const chat = await open('a')
    backend.submitting = async () => {
      backend.attaching = async () => opened('a', { history: [...run, said('Book it', backend.sent[0]!.id), answered('Booked')] })
      throw new Error('request timed out after 30s: prompt.submit')
    }
    await type('Book it')
    await press('Send')
    expect(chat.undelivered).toEqual([])
    expect(box().value).toBe('')
    expect(page()).toContain('Booked')
    expect(page()).not.toContain('Couldn’t send')
    expect(backend.sent).toHaveLength(1)
  })

  it('says it isn’t sure, keeps the words and leaves sending to you', async () => {
    backend.submitting = async () => { throw new Error('request timed out after 30s: prompt.submit') }
    const chat = await open('a')
    await type('Book it')
    await press('Send')
    expect(page()).toContain('The gateway didn’t confirm this reply.')
    expect(page()).not.toContain('Couldn’t send')
    expect(box().value).toBe('')
    await type('and a hotel')
    await press('Check Again')
    expect(box().value).toBe('and a hotel')
    expect(chat.undelivered).toHaveLength(1)
    expect(backend.sent).toHaveLength(1)
    await press('Put in Message Box')
    expect(box().value).toBe('Book it\n\nand a hotel')
    expect(backend.sent).toHaveLength(1)
  })

  it('doesn’t take the same words under another ID for it', async () => {
    backend.submitting = async () => {
      backend.attaching = async () => opened('a', { history: [...run, said('Book it', 'someone else’s')] })
      throw new Error('request timed out after 30s: prompt.submit')
    }
    const chat = await open('a')
    await type('Book it')
    await press('Send')
    expect(chat.undelivered).toMatchObject([{ text: 'Book it' }])
  })

  it('isn’t in doubt when an event named it first', async () => {
    const submit = held<string | null>()
    backend.submitting = () => submit.promise
    const chat = await open('a')
    await type('Book it')
    await press('Send')
    act(() => void inbox.route(event('message.start', 'a', { submission_id: backend.sent[0]!.id })))
    submit.reject(dropped())
    await settle()
    expect(chat.undelivered).toEqual([])
    expect(page()).toContain('Book it')
  })

  it('looks for it when the link is back', async () => {
    backend.submitting = async () => { throw dropped() }
    const chat = await open('a')
    await type('Book it')
    await press('Send')
    expect(backend.attaches).toBe(1)
    expect(chat.undelivered).toHaveLength(1)
    backend.attaching = async () => opened('a', { history: [...run, said('Book it', backend.sent[0]!.id), answered('Booked')] })
    await act(async () => inbox.detach())
    await settle()
    expect(chat.undelivered).toEqual([])
    expect(page()).toContain('Booked')
    expect(backend.sent).toHaveLength(1)
  })
})

describe('the link dropped while the Bot answers', () => {
  const ask = async () => {
    const chat = await open('a')
    await type('Tell me more')
    await press('Send')
    await act(async () => void inbox.route(event('message.start', 'a')))
    return chat
  }
  const reconnect = async () => {
    await act(async () => inbox.detach())
    await settle()
  }

  it('shows an answer that ended meanwhile', async () => {
    const chat = await ask()
    backend.attaching = async () => opened('a', { history: [...run, said('Tell me more'), answered('The whole answer')] })
    await reconnect()
    expect(page()).toContain('The whole answer')
    expect(chat.canReply).toBe(true)
    expect(backend.sent).toHaveLength(1)
  })

  it('goes on with one still coming, with what arrived while it attached', async () => {
    const chat = await ask()
    const attach = held<Opened>()
    backend.attaching = () => attach.promise
    await act(async () => inbox.detach())
    await act(async () => {
      inbox.route(event('message.delta', 'a', { text: 'The whole' }, 5))
      inbox.route(event('message.delta', 'other', { text: 'not ours' }, 6))
      inbox.route(event('message.delta', 'a', { text: ' answer' }, 6))
      inbox.route(event('message.complete', 'a', { text: 'The whole answer' }, 7))
    })
    attach.resolve(opened('a', { history: [...run, said('Tell me more')], running: true, inflight: { user: 'Tell me more', assistant: 'The whole' }, lastSequence: 5 }))
    await settle()
    expect(chat.state.isRunning).toBe(false)
    expect(chat.state.items.map((item) => 'text' in item.content && item.content.text)).toEqual(['Find papers', 'Two papers', 'Tell me more', 'The whole answer'])
  })

  it('tries again on the next link when this one goes too', async () => {
    await ask()
    backend.attaching = async () => { throw dropped() }
    await reconnect()
    expect(page()).toContain('Atlas is replying')
    backend.attaching = async () => opened('a', { history: [...run, said('Tell me more'), answered('The whole answer')] })
    await reconnect()
    expect(page()).toContain('The whole answer')
  })

  it('doesn’t attach again for a run that was quiet', async () => {
    const chat = await ask()
    await act(async () => void inbox.route(event('message.complete', 'a', { text: 'Done' }, 2)))
    await reconnect()
    expect(backend.attaches).toBe(1)
    expect(chat.sessionId).toBeNull()
  })
})
