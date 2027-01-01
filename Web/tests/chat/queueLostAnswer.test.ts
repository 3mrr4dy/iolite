/** A message queued behind a reply whose answer was lost: the gateway may have it, so nothing here sends it a second time. */
import { afterEach, describe, expect, it } from 'vitest'
import type { ThreadContext } from '@/model/chat/ChatThread'
import type { QueuedMessage } from '@/model/chat/queuedMessage'
import { chatOn, type Frame, ScriptedGateway, until } from './gateway'

const gateways: ScriptedGateway[] = []
afterEach(() => gateways.splice(0).forEach((gateway) => gateway.stop()))

const row = (id: string, text: string, status: string) => ({ admission_id: `adm-${id}`, input_id: id, text, status, controls: status === 'queued' ? ['steer'] : [] })
const said = (text: string, id: string) => ({ role: 'user', text, display_metadata: { submission_id: id } })
const snapshot = (more: object) => ({ session_id: 'local-chat', stored_session_id: 'stored', replay_epoch: 's1', last_sequence: 4, pending: [], ...more })
const working = (id: string, text: string, earlier: unknown[] = []) => ({ running: true, execution_generation: 4, display_messages: [...earlier, said(text, id)], pending: [row(id, text, 'started')] })
const event = (type: string, seq: number, payload: object) => ({ type, session_id: 'local-chat', replay_epoch: 's1', seq, payload })

/** A chat with a reply running, numbered so that a short drop can catch up. */
async function busyChat(extra: Partial<ThreadContext> = {}) {
  const gateway = new ScriptedGateway()
  gateways.push(gateway)
  await gateway.connect()
  const { thread } = chatOn(gateway, 'scout', extra)
  thread.open('local-chat')
  let next = 0
  /** Answers the chat's calls in the order they come, until it's attached. */
  const attach = async (full: object, missed: object[] = []) => {
    const calls: Frame[] = []
    while (!thread.isAttached) {
      await until(() => thread.isAttached || gateway.sent.length > next, 'the chat to attach')
      if (thread.isAttached) break
      const call = gateway.sent[next++]
      calls.push(call)
      if (call.method === 'session.events.since') gateway.reply(call.id, { events: missed, truncated: false, snapshot_required: false, replay_epoch: 's1' })
      else if (call.method === 'session.resume') gateway.reply(call.id, call.params.omit_messages ? { ...full, display_messages: [], messages_omitted: true } : full)
      else throw new Error(`Didn’t expect ${call.method}`)
    }
    return calls
  }
  const answer = (method: string, result: unknown, error?: { code: number; message: string }) => gateway.answer(next++, method, result, error)
  await attach(snapshot(working('first', 'Start')))
  const count = (method: string) => gateway.sent.filter((frame) => frame.method === method).length
  /** The link goes and comes back, as `LinkFollower` has the chat do. */
  const comeBack = async (full: object, missed: object[]) => {
    // What was out when the link went is never answered.
    next = gateway.sent.length
    gateway.drop()
    thread.detach()
    await until(() => !gateway.link.isOnline && thread.holdsQueue, 'the link to go')
    gateway.link.reconnect()
    await new Promise((resolve) => setTimeout(resolve, 0))
    gateway.socket.open()
    await until(() => gateway.link.isOnline, 'the link')
    thread.open('local-chat')
    return attach(full, missed)
  }
  return { gateway, thread, answer, count, comeBack, sent: () => gateway.sent.length > next }
}

describe('a queued message with no answer', () => {
  it('isn’t held as unsent when it ran while the connection was down', async () => {
    const { gateway, thread, count, comeBack, sent } = await busyChat()
    thread.enqueue('Book the table')
    await until(sent, 'the message to go')
    const id = gateway.sent.at(-1)!.params.submission_id as string
    await gatewayAnswered(comeBack, id)
    expect(thread.queue).toEqual([])
    expect(thread.state.items.flatMap((item) => (item.content.kind === 'user' ? [item.content.text] : []))).toEqual(['Start', 'Book the table', 'What time?'])
    expect([count('prompt.submit'), count('session.steer')]).toEqual([1, 0])
  })

  it('goes under its own ID, not into the reply, for Send Now', async () => {
    const { thread, answer, count, sent } = await busyChat()
    thread.enqueue('Book the table')
    const first = await answer('prompt.submit', undefined, { code: -32000, message: 'timed out' })
    await until(() => thread.holdsQueue, 'the queue to hold')
    thread.sendNow(thread.queue[0])
    await until(sent, 'the message to go')
    expect(count('session.steer')).toBe(0)
    const second = await answer('prompt.submit', { status: 'terminal', outcome: 'completed', admission_id: 'adm-1' })
    expect(second.submission_id).toBe(first.submission_id)
    await until(() => thread.queue.length === 0, 'the queue to clear')
  })

  it('still joins the reply for Send Now when the gateway turned it down', async () => {
    const { thread, answer, count } = await busyChat()
    thread.enqueue('Book the table')
    await answer('prompt.submit', undefined, { code: 4000, message: 'The queue is full' })
    await until(() => thread.holdsQueue, 'the queue to hold')
    thread.sendNow(thread.queue[0])
    expect((await answer('session.steer', { status: 'accepted' })).text).toBe('Book the table')
    expect(count('prompt.submit')).toBe(1)
  })

  it('withdraws the original by input ID before editing, even for a stale row and two taps', async () => {
    const { thread, answer, count } = await busyChat()
    thread.enqueue('Book the table')
    const rowAtSubmit = thread.queue[0]
    const first = await answer('prompt.submit', undefined, { code: -32000, message: 'timed out' })
    await until(() => thread.holdsQueue, 'the queue to hold')
    thread.editQueued(rowAtSubmit)
    thread.editQueued(rowAtSubmit)
    thread.resumeQueue()
    expect(thread.prefill).not.toBe('Book the table')
    const cancel = await answer('prompt.cancel', { status: 'terminal', outcome: 'cancelled', admission_id: '' })
    expect(cancel.input_id).toBe(first.submission_id)
    expect(cancel.admission_id).toBeUndefined()
    await until(() => thread.prefill === 'Book the table', 'the editor to open')
    expect([count('prompt.submit'), count('prompt.cancel'), count('session.steer')]).toEqual([1, 1, 0])
    expect(thread.queue).toEqual([])
  })

  it('keeps the original when cancellation is uncertain and never offers an already completed turn for editing', async () => {
    const { thread, answer, count } = await busyChat()
    thread.enqueue('Book the table')
    const first = await answer('prompt.submit', undefined, { code: -32000, message: 'timed out' })
    await until(() => thread.holdsQueue, 'the queue to hold')
    thread.editQueued(thread.queue[0])
    await answer('prompt.cancel', undefined, { code: -32000, message: 'timed out' })
    await until(() => !thread.takenBack.has(first.submission_id as string), 'the withdrawal to finish')
    expect(thread.queue).toMatchObject([{ id: first.submission_id, isHeld: true }])
    thread.editQueued(thread.queue[0])
    await answer('prompt.cancel', { status: 'terminal', outcome: 'completed' })
    await until(() => thread.queue.length === 0, 'the completed message to leave')
    expect(thread.prefill).not.toBe('Book the table')
    expect(count('prompt.submit')).toBe(1)
  })

  it('keeps a waiting message with an uncertain receipt out of the editor until cancelled', async () => {
    const { thread, answer, count } = await busyChat()
    thread.outboxPaused = true
    thread.restoreOutbox([{ text: 'Next run', id: 'next', isHeld: false, targetSession: 'stored', outbox: 'sending' }])
    const pending = thread.queue[0]
    thread.editUnsent(pending)
    thread.retryUnsent(pending)
    const cancel = await answer('prompt.cancel', { status: 'terminal', outcome: 'cancelled' })
    expect(cancel.input_id).toBe('next')
    await until(() => thread.prefill === 'Next run', 'the withdrawn message')
    expect(count('prompt.submit')).toBe(0)
  })

  it('recovers a cancelled draft with no extra send when the cancel reply was lost', async () => {
    const { thread, answer, count } = await busyChat()
    thread.restoreOutbox([{ id: 'legacy', isHeld: true, text: 'Old draft', targetSession: 'stored' }])
    thread.sendNow(thread.queue[0])
    const check = await answer('prompt.submit', { status: 'terminal', outcome: 'cancelled' })
    expect(check.submission_id).toBe('legacy')
    await until(() => thread.holdsQueue, 'the draft to return')
    expect(thread.queue[0].id).not.toBe('legacy')
    expect(thread.queue[0].text).toBe('Old draft')
    expect([count('session.steer'), count('prompt.submit')]).toEqual([0, 1])
  })

  it('remembers after a reload that the gateway may have it', async () => {
    const kept: QueuedMessage[][] = []
    const { thread, answer } = await busyChat({ outboxChanged: (items) => kept.push(items) })
    thread.enqueue('Book the table')
    await answer('prompt.submit', undefined, { code: -32000, message: 'timed out' })
    await until(() => thread.holdsQueue, 'the queue to hold')
    const next = await busyChat()
    next.thread.restoreOutbox(kept.at(-1)!)
    next.thread.sendNow(next.thread.queue[0])
    expect((await next.answer('prompt.submit', { status: 'queued', admission_id: 'adm-1' })).submission_id).toBe(thread.queue[0].id)
    expect(next.count('session.steer')).toBe(0)
  })
})

/** The gateway took the message and answered it, and another device's has started since. */
function gatewayAnswered(comeBack: (full: object, missed: object[]) => Promise<Frame[]>, id: string) {
  const done = (answer: string) => ({ role: 'assistant', text: answer })
  const full = snapshot({
    ...working('other', 'What time?', [said('Start', 'first'), done('Started'), said('Book the table', id), done('Booked')]),
    last_sequence: 10
  })
  return comeBack(full, [
    event('message.complete', 5, { status: 'complete', text: 'Started', submission_id: 'first' }),
    event('message.start', 6, {}),
    event('session.info', 7, { running: true, pending: [row(id, 'Book the table', 'started')] }),
    event('message.complete', 8, { status: 'complete', text: 'Booked', submission_id: id }),
    event('message.start', 9, {}),
    event('session.info', 10, { running: true, pending: [row('other', 'What time?', 'started')] })
  ])
}
