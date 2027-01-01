// @vitest-environment jsdom
/** An edit, an undo or a steer whose answer is lost: never asked for twice, and your words kept. */
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { QueuedMessage } from '@/model/chat/queuedMessage'
import { Drafts } from '@/model/drafts'
import { type ScriptedGateway, until } from './gateway'
import { openChat } from './play'

const gateways: ScriptedGateway[] = []
beforeEach(() => localStorage.clear())
afterEach(() => gateways.splice(0).forEach((gateway) => gateway.stop()))

const history = [
  { role: 'user', text: 'First', row_id: 1 },
  { role: 'assistant', text: 'One', row_id: 2 },
  { role: 'user', text: 'Second', row_id: 3 },
  { role: 'assistant', text: 'Two', row_id: 4 }
]
const chat = (display_messages: unknown[], more = {}) => ({ session_id: 'local-chat', running: false, display_messages, pending: [], execution_generation: 3, revision: 5, ...more })
const lost = { code: -32000, message: 'timed out' }

async function open(resume: unknown = chat(history)) {
  const opened = await openChat(resume)
  gateways.push(opened.gateway)
  const drafts = new Drafts('gw')
  opened.thread.context.outboxChanged = (outbox) => drafts.setOutbox('scout', outbox)
  const said = () => opened.thread.state.items.flatMap((item) => (item.content.kind === 'user' ? [item.content.text] : []))
  const count = (method: string) => opened.gateway.sent.filter((frame) => frame.method === method).length
  return { ...opened, said, count }
}
/** What the next visit finds. */
const nextVisit = (): QueuedMessage[] => new Drafts('gw').outbox('scout')

describe('an edit of an earlier message', () => {
  it('is let go when the gateway’s copy shows it arrived', async () => {
    const { thread, gateway, said, count } = await open()
    const edited = thread.editMessage(thread.state.items[0], 'First, again')
    // Kept before the gateway is asked to cut anything.
    expect(nextVisit()).toMatchObject([{ text: 'First, again', outbox: 'confirming' }])
    await gateway.answer(1, 'session.mutate', { revision: 6, rewound_count: 4 })
    const { submission_id } = await gateway.answer(2, 'prompt.submit', undefined, lost)
    await edited
    await gateway.answer(3, 'session.resume', chat([{ role: 'user', text: 'First, again', row_id: 5, display_metadata: { submission_id } }], { running: true }))
    await until(() => thread.isAttached, 'the chat to load again')
    expect([thread.undelivered, thread.prefill, said(), thread.state.isRunning]).toEqual([[], null, ['First, again'], true])
    expect([count('prompt.submit'), nextVisit()]).toEqual([1, []])
  })

  it.each([
    ['cut or sent', history, ['First', 'Second']],
    ['sent, after the cut', [], []]
  ])('stays for you to send when it wasn’t %s', async (_what, left, shown) => {
    const { thread, gateway, said, count } = await open()
    const edited = thread.editMessage(thread.state.items[0], 'Second')
    await gateway.answer(1, 'session.mutate', undefined, lost)
    await edited
    await gateway.answer(2, 'session.resume', chat(left))
    await until(() => thread.isAttached, 'the chat to load again')
    // A later message has the same words, so they don't say it arrived.
    expect([thread.undelivered.map((item) => item.text), said()]).toEqual([['Second'], shown])
    expect([count('session.mutate'), count('prompt.submit')]).toEqual([1, 0])
  })

  it('goes back in the box, and nowhere else, when the gateway turns it down', async () => {
    const { thread, gateway } = await open()
    const edited = thread.editMessage(thread.state.items[0], 'First, again')
    await gateway.answer(1, 'session.mutate', undefined, { code: 4009, message: 'a reply is running' })
    await gateway.answer(2, 'session.history', { messages: history })
    await edited
    expect([thread.prefill, thread.undelivered, nextVisit()]).toEqual(['First, again', [], []])
  })
})

describe('an undo with no answer', () => {
  it('isn’t asked for again when it happened, so an edit goes on from there', async () => {
    const { thread, gateway, said, count } = await open()
    const edited = thread.editMessage(thread.lastSent!, 'Second, but shorter')
    await gateway.answer(1, 'session.history', { messages: history })
    await gateway.answer(2, 'session.mutate', undefined, lost)
    await gateway.answer(3, 'session.history', { messages: history.slice(0, 2) })
    await edited
    await gateway.answer(4, 'prompt.submit', { status: 'started' })
    expect([said(), count('session.mutate'), thread.prefill]).toEqual([['First', 'Second, but shorter'], 1, null])
    await until(() => thread.deliveries.length === 0, 'the message to settle')
  })

  it('gives an edit’s words back when your message is still there', async () => {
    const { thread, gateway, said, count } = await open()
    const edited = thread.editMessage(thread.lastSent!, 'Second, but shorter')
    await gateway.answer(1, 'session.history', { messages: history })
    await gateway.answer(2, 'session.mutate', undefined, lost)
    await gateway.answer(3, 'session.history', { messages: history })
    await edited
    expect([said(), thread.prefill, count('prompt.submit')]).toEqual([['First', 'Second'], 'Second, but shorter', 0])
    expect(thread.state.items.at(-1)?.content).toEqual({ kind: 'notice', text: 'Couldn’t confirm the undo. Your message is still here.' })
  })

  it('can’t take the message before it the second time, when it lands late', async () => {
    const { thread, gateway, said, count } = await open()
    const undone = thread.undo()
    // It happened, and this page still shows the message.
    await gateway.answer(1, 'session.history', { messages: history.slice(0, 2) })
    await gateway.answer(2, 'session.history', { messages: history.slice(0, 2) })
    expect(await undone).toBe(false)
    expect([said(), count('session.mutate')]).toEqual([['First'], 0])
  })

  it('loads the chat again when its copy can’t be read either', async () => {
    const { thread, gateway, said } = await open()
    const undone = thread.undo()
    await gateway.answer(1, 'session.history', { messages: history })
    await gateway.answer(2, 'session.mutate', undefined, lost)
    await gateway.answer(3, 'session.history', undefined, lost)
    expect(await undone).toBe(false)
    expect(thread.rewindUnavailable).not.toBeNull()
    await gateway.answer(4, 'session.resume', chat(history.slice(0, 2)))
    await until(() => thread.isAttached, 'the chat to load again')
    expect(said()).toEqual(['First'])
  })
})

describe('a message to the running reply', () => {
  it.each([
    ['lost', undefined, lost],
    ['unsure', { status: 'rejected', text: 'Also cats' }, undefined]
  ])('is kept, and never sent as a turn, when its answer is %s', async (_what, result, error) => {
    const { thread, gateway, count } = await open(chat(history, { running: true }))
    thread.send('Also cats')
    await gateway.answer(1, 'session.steer', result, error)
    await until(() => thread.undelivered.length === 1, 'the message to be unconfirmed')
    expect(nextVisit()).toMatchObject([{ text: 'Also cats', outbox: 'unconfirmed' }])
    thread.checkDeliveries()
    await gateway.answer(2, 'session.resume', chat([...history, { role: 'user', text: 'Also cats', row_id: 5 }]))
    await until(() => thread.isAttached, 'the chat to load again')
    expect([thread.undelivered, count('session.steer'), count('prompt.submit')]).toEqual([[], 1, 0])
  })
})
