// @vitest-environment jsdom
/** What you wrote or attached, when the connection goes at the worst moment: nothing lost, nothing sent twice. */
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { Attachment } from '@/model/chat/attachment'
import type { QueuedMessage } from '@/model/chat/queuedMessage'
import { draftsKey, Drafts } from '@/model/drafts'
import { eventFrame, type Frame, type ScriptedGateway, until } from './gateway'
import { openChat } from './play'

const gateways: ScriptedGateway[] = []
beforeEach(() => localStorage.clear())
afterEach(() => gateways.splice(0).forEach((gateway) => gateway.stop()))

const idle = { session_id: 'local-chat', running: false, display_messages: [{ role: 'user', text: 'Hi' }, { role: 'assistant', text: 'Hello' }], pending: [] }
const row = (id: string, text: string, status = 'queued') => ({ admission_id: `adm-${id}`, input_id: id, text, status, controls: ['steer', 'replace'], steering: false })
const running = (pending: unknown[] = []) => ({ ...idle, running: true, execution_generation: 4, pending })
const lost = { code: -32000, message: 'timed out' }
const picture = (name = 'cat.png'): Attachment => ({ id: name, name, data: new Blob(['x'], { type: 'image/png' }) })
const uploaded = (name = 'cat.png') => ({ attached: true, path: `/cache/${name}`, mime: 'image/png' })

async function open(resume: unknown = idle) {
  const opened = await openChat(resume)
  gateways.push(opened.gateway)
  const drafts = new Drafts('gw')
  opened.thread.context.outboxChanged = (outbox) => drafts.setOutbox('scout', outbox)
  return opened
}
const submits = (gateway: ScriptedGateway) => gateway.sent.filter((frame) => frame.method === 'prompt.submit').map((frame) => frame.params as Frame)
/** What the next visit finds. */
const nextVisit = (): QueuedMessage[] => new Drafts('gw').outbox('scout')
async function reattach({ thread, gateway }: Awaited<ReturnType<typeof open>>, resume: unknown) {
  thread.detach()
  const index = gateway.sent.length
  thread.open('local-chat')
  await gateway.answer(index, 'session.resume', resume)
  await until(() => thread.isAttached, 'the chat to attach again')
}

describe('a message with a picture', () => {
  it('keeps the picture when the answer to its send never comes, and the next message goes without it', async () => {
    const { thread, gateway } = await open()
    const cat = picture()
    void thread.sendWithAttachments('Look', [cat])
    await gateway.answer(1, 'image.attach_bytes', uploaded())
    const first = await gateway.answer(2, 'prompt.submit', undefined, lost)
    expect(first.attachments).toEqual([{ path: '/cache/cat.png', mime: 'image/png' }])
    await until(() => thread.undelivered.length === 1, 'the message to be unconfirmed')
    expect(thread.undelivered[0].originals).toEqual([cat])
    // Without the bytes, which only memory holds.
    expect(nextVisit()).toMatchObject([{ text: 'Look', files: [{ kind: 'image', path: '/cache/cat.png' }] }])
    expect(localStorage.getItem(`usualbot.${draftsKey('gw')}`)).not.toContain('originals')

    thread.send('Never mind')
    await until(() => submits(gateway).length === 2, 'the next message')
    expect(submits(gateway)[1].attachments).toBeUndefined()
  })

  it('waits with its files when the connection goes after the last one is up', async () => {
    const opened = await open()
    const { thread, gateway } = opened
    const sent = thread.sendWithAttachments('Look', [picture()])
    await until(() => gateway.sent.length === 2, 'the upload')
    // The socket's news reaches the chat just as the upload's answer does.
    gateway.reply(gateway.sent[1].id, uploaded())
    thread.detach()
    expect(await sent).toBe(true)
    expect(thread.outbox).toMatchObject([{ text: 'Look', outbox: 'waiting' }])
    expect(nextVisit()).toMatchObject([{ files: [{ path: '/cache/cat.png' }] }])
    await reattach(opened, idle)
    await until(() => submits(gateway).length === 1, 'the message to go')
    expect(submits(gateway)[0]).toMatchObject({ text: 'Look', attachments: [{ path: '/cache/cat.png', mime: 'image/png' }] })
  })

  it('can go again after a reload, under its own ID so it can’t arrive twice', async () => {
    const { thread, gateway } = await open()
    thread.restoreOutbox([{ id: 'x', text: 'Look', isHeld: false, outbox: 'confirming', copies: null, hadFiles: true, files: [{ kind: 'image', path: '/cache/cat.png' }] }])
    expect(submits(gateway)).toEqual([])
    thread.sendAgain(thread.undelivered[0])
    const again = await gateway.answer(1, 'prompt.submit', { status: 'terminal' })
    expect(again).toMatchObject({ submission_id: 'x', attachments: [{ path: '/cache/cat.png', mime: 'image/png' }] })
    await until(() => nextVisit().length === 0, 'the message to settle')
    expect([thread.undelivered, thread.queue]).toEqual([[], []])
  })

  it('frees the box as it goes, not when the gateway answers', async () => {
    const { thread, gateway } = await open()
    const sent = thread.sendWithAttachments('Look', [picture()])
    await gateway.answer(1, 'image.attach_bytes', uploaded())
    expect(await sent).toBe(true)
    expect(nextVisit()).toMatchObject([{ text: 'Look', outbox: 'confirming' }])
  })

  it('comes back when Send Now takes it out of the queue and can’t send it', async () => {
    const { thread, gateway } = await open()
    const cat = picture()
    thread.queue = [{ id: 'q', text: 'Look', isHeld: false, admissionId: 'adm-q', files: [{ kind: 'image', path: '/cache/cat.png' }], originals: [cat] }]
    thread.sendNow(thread.queue[0])
    await gateway.answer(1, 'prompt.cancel', { status: 'terminal', outcome: 'cancelled' })
    const { submission_id } = await gateway.answer(2, 'prompt.submit', undefined, lost)
    expect(submission_id).not.toBe('q')
    await until(() => thread.undelivered.length === 1, 'the message to be unconfirmed')
    expect(thread.undelivered[0]).toMatchObject({ text: 'Look', originals: [cat] })
  })
})

describe('a queued message', () => {
  it('is kept for the next visit while held here, and on its way', async () => {
    const { thread, gateway } = await open(running())
    thread.enqueue('Then the logs')
    // Not answered yet: a page closed now sends it again under the same ID.
    const { submission_id } = (await until(() => gateway.sent.length === 2, 'the submit'), gateway.sent[1].params)
    expect(nextVisit()).toMatchObject([{ id: submission_id, text: 'Then the logs', outbox: 'sending' }])
    await gateway.answer(1, 'prompt.submit', undefined, lost)
    await until(() => thread.holdsQueue, 'the queue to hold')
    expect(nextVisit()).toMatchObject([{ id: submission_id, isHeld: true }])

    const later = await open()
    later.thread.restoreOutbox(nextVisit())
    await new Promise((resolve) => setTimeout(resolve, 10))
    // Held is held: it waits for you.
    expect(later.thread.queue).toMatchObject([{ id: submission_id, isHeld: true }])
    expect(submits(later.gateway)).toEqual([])
    later.thread.removeQueued(later.thread.queue[0])
    const cancelled = await later.gateway.answer(1, 'prompt.cancel', { status: 'terminal', outcome: 'cancelled' })
    expect(cancelled.input_id).toBe(submission_id)
    await until(() => nextVisit().length === 0, 'it to be forgotten')
  })

  it('isn’t kept once the gateway has it', async () => {
    const { thread, gateway } = await open(running())
    thread.enqueue('Then the logs')
    await gateway.answer(1, 'prompt.submit', { status: 'queued', admission_id: 'adm-1' })
    await until(() => nextVisit().length === 0, 'the gateway to have it')
    expect(thread.queue).toHaveLength(1)
  })

  it('goes from here when the history shows an unheard try did arrive', async () => {
    const opened = await open(running())
    const { thread, gateway } = opened
    thread.enqueue('Then the logs')
    const { submission_id } = await gateway.answer(1, 'prompt.submit', undefined, lost)
    await until(() => thread.holdsQueue, 'the queue to hold')
    await reattach(opened, { ...idle, display_messages: [...idle.display_messages, { role: 'user', text: 'Then the logs', display_metadata: { submission_id } }, { role: 'assistant', text: 'Clean.' }] })
    expect(thread.queue).toEqual([])
  })

  it('keeps its ID for Send Now after an unheard try', async () => {
    const { thread, gateway } = await open(running())
    thread.enqueue('Then the logs')
    const first = await gateway.answer(1, 'prompt.submit', undefined, lost)
    await until(() => thread.holdsQueue, 'the queue to hold')
    gateway.deliver(eventFrame('message.complete', { status: 'complete', text: 'Done' }, 'local-chat', 5))
    await until(() => !thread.state.isRunning, 'the reply to end')
    thread.sendNow(thread.queue[0])
    await until(() => submits(gateway).length === 2, 'the second try')
    expect(submits(gateway)[1].submission_id).toBe(first.submission_id)
    // The first try had run: nothing starts, and the chat doesn't wait for a reply.
    await gateway.answer(2, 'prompt.submit', { status: 'terminal' })
    await until(() => thread.queue.length === 0, 'it to settle')
    expect(thread.state.isRunning).toBe(false)
  })

  it('is held here when Edit took it back and the answer was lost, unless it’s still listed', async () => {
    for (const listed of [false, true]) {
      const opened = await open(running([row('q1', 'Skip the tests')]))
      const { thread, gateway } = opened
      thread.editQueued(thread.queue[0])
      await gateway.answer(1, 'prompt.cancel', undefined, lost)
      await until(() => thread.queue.length === 1, 'it to show again')
      await reattach(opened, running(listed ? [row('q1', 'Skip the tests')] : []))
      expect(thread.queue).toMatchObject([{ text: 'Skip the tests', isHeld: !listed }])
      // The gateway knows the old ID as cancelled for good.
      expect(thread.queue[0].id === 'q1').toBe(listed)
    }
  })

  it('keeps a late cancellation out of a replacement chat’s editor', async () => {
    const opened = await open(running())
    const { thread, gateway } = opened
    thread.enqueue('Only here')
    await gateway.answer(1, 'prompt.submit', { status: 'queued', admission_id: 'one' })
    await until(() => thread.queue[0]?.admissionId === 'one', 'the gateway receipt')
    thread.editQueued(thread.queue[0])
    await until(() => gateway.sent.length === 3, 'the withdrawal')
    await reattach(opened, { ...idle, stored_session_id: 'other' })
    await gateway.answer(2, 'prompt.cancel', { status: 'terminal', outcome: 'cancelled' })
    await until(() => thread.undelivered.length === 1, 'the original draft')
    expect(thread.prefill).not.toBe('Only here')
    expect(thread.undelivered[0]).toMatchObject({ targetSession: 'local-chat', text: 'Only here' })
    expect(submits(gateway)).toHaveLength(1)
  })

  it('stays gone when Remove was what lost its answer', async () => {
    const opened = await open(running([row('q1', 'Skip the tests')]))
    opened.thread.removeQueued(opened.thread.queue[0])
    await opened.gateway.answer(1, 'prompt.cancel', undefined, lost)
    await until(() => opened.thread.queue.length === 1, 'it to show again')
    await reattach(opened, running())
    expect(opened.thread.queue).toEqual([])
  })
})

it('shows your own message when its turn starts after the chat attached again', async () => {
  const opened = await open()
  const { thread, gateway } = opened
  thread.send('Book it')
  const { submission_id } = await gateway.answer(1, 'prompt.submit', { status: 'queued', admission_id: 'adm-1' })
  await until(() => thread.deliveries.length === 0, 'the message to settle')
  await reattach(opened, { ...idle, pending: [row(submission_id, 'Book it')] })
  gateway.deliver(eventFrame('message.start', {}, 'local-chat', 20))
  gateway.deliver(eventFrame('session.info', { running: true, pending: [row(submission_id, 'Book it', 'started')] }, 'local-chat', 21))
  await until(() => thread.lastSeq >= 21, 'the turn to start')
  expect(thread.state.items.filter((item) => item.content.kind === 'user' && item.content.text === 'Book it')).toHaveLength(1)
})

describe('a replacement Bot Chat', () => {
  it('holds a file uploaded before the disconnect when a different chat takes its place', async () => {
    const opened = await open()
    const { thread, gateway } = opened
    const sent = thread.sendWithAttachments('Check this one', [picture()])
    await until(() => gateway.sent.length === 2, 'the upload')
    gateway.reply(gateway.sent[1].id, uploaded())
    thread.detach()
    expect(await sent).toBe(true)
    const saved = nextVisit()
    const other = await open({ ...idle, session_id: 'new-chat' })
    other.thread.restoreOutbox(saved)
    expect(submits(other.gateway)).toEqual([])
    expect(other.thread.undelivered).toMatchObject([{ text: 'Check this one' }])
    other.thread.sendAgain(other.thread.undelivered[0])
    expect(submits(other.gateway)).toEqual([])
  })

  it.each(['Stop', 'an Edit whose answer was lost'])('doesn’t get the old chat’s file from a message held by %s', async (how) => {
    const opened = await open(running())
    const { thread, gateway } = opened
    const sent = thread.sendWithAttachments('Check this one', [picture()])
    await gateway.answer(1, 'image.attach_bytes', uploaded())
    expect(await sent).toBe(true)
    await gateway.answer(2, 'prompt.submit', { status: 'queued', admission_id: 'adm-1' })
    await until(() => thread.queue[0]?.admissionId !== undefined, 'the message to be queued')
    if (how === 'Stop') {
      thread.stop()
      await gateway.answer(3, 'prompt.cancel', { status: 'terminal', outcome: 'cancelled' })
    } else {
      thread.editQueued(thread.queue[0])
      await gateway.answer(3, 'prompt.cancel', undefined, lost)
      await until(() => thread.queue.length === 1, 'it to show again')
      await reattach(opened, running())
    }
    await until(() => thread.holdsQueue, 'the message to be held')
    await reattach(opened, { ...idle, stored_session_id: 'other' })
    thread.resumeQueue()
    await new Promise((resolve) => setTimeout(resolve, 10))
    expect(submits(gateway)).toHaveLength(1)
    expect([...thread.queue, ...thread.undelivered]).toMatchObject([{ text: 'Check this one', outbox: 'unconfirmed', targetSession: 'local-chat' }])
  })

  it('does not take a matching submission ID from another stored session as confirmation', async () => {
    const opened = await open()
    opened.thread.send('Review it')
    const { submission_id } = await opened.gateway.answer(1, 'prompt.submit', undefined, lost)
    await until(() => opened.thread.undelivered.length === 1, 'no reply')
    await reattach(opened, { ...idle, stored_session_id: 'other', display_messages: [{ role: 'user', text: 'Review it', display_metadata: { submission_id } }] })
    expect(opened.thread.undelivered).toMatchObject([{ id: submission_id }])
    expect(submits(opened.gateway)).toHaveLength(1)
  })
})

it('a new live connection to the original stored chat may use its own uploaded file', async () => {
  const { thread, gateway } = await open({ ...idle, session_id: 'fresh-connection', stored_session_id: 'original' })
  thread.restoreOutbox([{
    id: 'same-id', text: 'Review', targetSession: 'original', isHeld: false, outbox: 'sending',
    files: [{ kind: 'image', path: '/cache/photo.png' }]
  }])
  const sent = await gateway.answer(1, 'prompt.submit', { status: 'terminal' })
  expect(sent).toMatchObject({ submission_id: 'same-id', attachments: [{ path: '/cache/photo.png' }] })
  expect(submits(gateway)).toHaveLength(1)
})
