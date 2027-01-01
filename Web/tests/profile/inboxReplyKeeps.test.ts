// @vitest-environment jsdom
/** What you wrote to a routine's result, across reloads, gateways and sign-ins. A new `RoutineInbox` over the same storage is the page opened again. */
import 'fake-indexeddb/auto'
import type { GatewayEvent } from '@vendor/hermes/gateway-events'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { GatewayRPCError } from '@/gateway/channel'
import { errorWords } from '@/gateway/errors'
import { local, ownerKey } from '@/lib/storage'
import type { Opened } from '@/model/chat/botChat'
import { attachFeatures } from '@/model/gateway/attachments'
import { GatewayStore } from '@/model/gateway/store'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { OfflineCache, offlineCache } from '@/model/offline/OfflineCache'
import { GatewayInbox, routineInbox, storedHistory } from '@/model/routines/inbox'
import { keptRepliesLimit, ReplyKeeps, routineRepliesKey } from '@/model/routines/replyKeeps'
import { FakeLink, fakeHTTP, fakeSharedStore } from '../model/fakes'
import { held, leaveMidSubmit, onDisk, opened, page, result, run, said, settle, shown, timedOut } from './inboxReplyFixtures'

beforeEach(() => window.localStorage.clear())
afterEach(() => {
  local.bind(null)
  vi.restoreAllMocks()
})

describe('after a reload', () => {
  it('has what you were writing, for its own result only', async () => {
    const before = page()
    ;(await before.open('a')).write('  for a\n')
    ;(await before.open('b')).write('for b')
    const after = page()
    expect((await after.open('a')).draft).toBe('  for a\n')
    expect((await after.open('b')).draft).toBe('for b')
    expect((await after.open('c')).draft).toBe('')
    expect((await after.open('a', 'ops')).draft).toBe('')
  })

  it.each([false, true])('keeps an uncertain reply’s ID across Put Back and reload until edited (%s)', async (edit) => {
    const id = await leaveMidSubmit()
    const box = await page().open('a')
    box.putBack(id)
    const after = page()
    const chat = await after.open('a')
    expect(chat.draft).toBe('Book it')
    if (edit) chat.write('Book it tomorrow')
    await chat.send()
    expect(after.backend.sent).toHaveLength(1)
    expect(after.backend.sent[0]?.id === id).toBe(!edit)
    expect(onDisk()).toBeNull()
  })

  it('withdraws a put-back copy after confirmation without clearing a newer draft', async () => {
    for (const edit of [true, false]) {
      const id = await leaveMidSubmit()
      const box = await page().open('a')
      box.putBack(id)
      if (edit) box.write('Book it tomorrow')
      const after = page()
      after.backend.stored.a = [...run, said('Book it', id)]
      const chat = await after.open('a')
      expect(chat.draft).toBe(edit ? 'Book it tomorrow' : '')
      expect(after.backend.sent).toEqual([])
      chat.write('')
    }
  })

  it('does not submit when the last check before sending confirms the put-back copy', async () => {
    const id = await leaveMidSubmit()
    const { open, backend } = page()
    const chat = await open('a')
    chat.putBack(id)
    backend.attaching = async (item) => opened(item.sessionId, { history: [...run, said('Book it', id)] })
    await chat.send()
    expect(backend.sent).toEqual([])
    expect(chat.draft).toBe('')
    expect(onDisk()).toBeNull()
  })

  it('keeps nothing once the gateway took the reply', async () => {
    const { open } = page()
    const chat = await open('a')
    chat.write('Book it')
    await chat.send()
    expect(onDisk()).toBeNull()
  })

  it('puts a reply back in the box when the page went before asking the gateway', async () => {
    const before = page()
    before.backend.attaching = () => new Promise(() => {})
    const chat = await before.open('a')
    chat.write('Book it')
    void chat.send()
    const after = page()
    const again = await after.open('a')
    expect(again.draft).toBe('Book it')
    expect(again.undelivered).toEqual([])
    expect(after.backend.sent).toEqual([])
  })

  it('puts it beside newer words instead', async () => {
    const before = page()
    before.backend.attaching = () => new Promise(() => {})
    const chat = await before.open('a')
    chat.write('older')
    void chat.send()
    chat.write('newer')
    const again = await page().open('a')
    expect(again.draft).toBe('newer')
    expect(again.undelivered).toMatchObject([{ text: 'older', failure: expect.any(String) }])
  })

  it('keeps the exact ID of one the gateway was asked to take, and sends nothing', async () => {
    const id = await leaveMidSubmit()
    const { backend, inbox, open } = page()
    const chat = await open('a')
    expect(chat.undelivered).toEqual([{ id, text: 'Book it' }])
    expect(chat.draft).toBe('')
    inbox.detach()
    await settle()
    await chat.check()
    expect(chat.undelivered).toEqual([{ id, text: 'Book it' }])
    expect(backend.sent).toEqual([])
    expect((await page().open('a')).undelivered).toEqual([{ id, text: 'Book it' }])
  })

  it('has the ID in storage before the gateway is asked', async () => {
    const { backend, open } = page()
    let kept: string | null = null
    backend.submitting = async () => { kept = onDisk(); return null }
    const chat = await open('a')
    chat.write('Book it')
    await chat.send()
    expect(kept).toContain(backend.sent[0]!.id)
  })
})

describe('looking for a reply in doubt', () => {
  it('finds its ID in the stored run, sends nothing and doesn’t stay attached to a quiet run', async () => {
    const id = await leaveMidSubmit()
    const { backend, inbox, open } = page()
    backend.stored.a = [...run, said('Book it', id)]
    backend.attaching = async () => opened('a', { history: [...run, said('Book it', id), { role: 'assistant', text: 'Booked', reactions: [] }] })
    const chat = await open('a')
    expect(chat.undelivered).toEqual([])
    expect(shown(chat)).toEqual(['Two papers', 'Book it', 'Booked'])
    expect([backend.attaches, backend.detached, chat.sessionId]).toEqual([1, ['a'], null])
    inbox.detach()
    await settle()
    expect(backend.attaches).toBe(1)
    expect(backend.sent).toEqual([])
    expect(onDisk()).toBeNull()
  })

  it('isn’t satisfied by the same words, a Bot’s message or another run', async () => {
    const id = await leaveMidSubmit()
    const { backend, open } = page()
    backend.stored.a = [...run, said('Book it'), said('Book it', 'another'), { ...said('Book it', id), role: 'assistant' }]
    backend.stored.b = [said('Book it', id)]
    expect((await open('b')).undelivered).toEqual([])
    expect((await open('a')).undelivered).toEqual([{ id, text: 'Book it' }])
  })

  it('finds it once the link is back, when the run couldn’t be read before', async () => {
    const id = await leaveMidSubmit()
    const { backend, inbox, open } = page()
    const read = vi.spyOn(backend, 'messages').mockRejectedValueOnce(new Error(errorWords.disconnected))
    const chat = await open('a')
    expect(chat.undelivered).toHaveLength(1)
    read.mockResolvedValue([said('Book it', id)])
    inbox.detach()
    await settle()
    expect(chat.phase).toBe('ready')
    expect(chat.undelivered).toEqual([])
    expect(backend.sent).toEqual([])
  })

  it('follows the answer live when the Bot is still at it', async () => {
    const id = await leaveMidSubmit()
    const { backend, inbox, open } = page()
    backend.stored.a = [...run, said('Book it', id)]
    backend.attaching = async () => opened('live', { history: [...run, said('Book it', id)], running: true, inflight: { user: 'Book it', assistant: 'Boo' }, lastSequence: 5 })
    const chat = await open('a')
    expect(chat.state.isRunning).toBe(true)
    expect(chat.canReply).toBe(false)
    const event = (type: string, session: string, text: string, seq: number) => inbox.route({ type, session_id: session, seq, payload: { text } } as unknown as GatewayEvent)
    expect(event('message.delta', 'other', 'not ours', 6)).toBe(false)
    event('message.delta', 'live', 'ked', 7)
    event('message.complete', 'live', 'Booked', 8)
    expect(shown(chat)).toEqual(['Two papers', 'Book it', 'Booked'])
    expect(chat.canReply).toBe(true)
    expect([backend.attaches, backend.sent]).toEqual([1, []])
  })

  it('catches up on the next link when this one goes before it can follow', async () => {
    const id = await leaveMidSubmit()
    const { backend, inbox, open } = page()
    backend.stored.a = [...run, said('Book it', id)]
    backend.attaching = async () => { throw new Error(errorWords.disconnected) }
    const chat = await open('a')
    expect(shown(chat)).toEqual(['Two papers', 'Book it'])
    backend.attaching = async () => opened('a', { running: true })
    inbox.detach()
    await settle()
    expect(chat.state.isRunning).toBe(true)
    expect([backend.attaches, backend.sent]).toEqual([2, []])
  })

  it('finds one still queued when you check again', async () => {
    const id = await leaveMidSubmit()
    const { backend, open } = page()
    backend.attaching = async () => opened('a', { queue: { pending: [{ input_id: id }] } as unknown as Opened['queue'] })
    const chat = await open('a')
    await chat.check()
    expect(chat.undelivered).toEqual([])
    expect(onDisk()).toBeNull()
    expect(backend.sent).toEqual([])
  })

  it('takes an event that names it', async () => {
    const before = page()
    before.backend.submitting = async () => { throw timedOut() }
    const chat = await before.open('a')
    chat.write('Book it')
    await chat.send()
    await settle()
    expect(onDisk()).toContain(before.backend.sent[0]!.id)
    before.inbox.route({ type: 'message.start', session_id: 'a', seq: 9, payload: { submission_id: before.backend.sent[0]!.id } } as unknown as GatewayEvent)
    expect(onDisk()).toBeNull()
  })

  it('reads the ID from a stored row’s metadata, for your messages only', async () => {
    const row = { role: 'user', content: 'Book it', display_metadata: { submission_id: 'mine' } }
    expect(storedHistory(row)?.submissionId).toBe('mine')
    expect(storedHistory({ ...row, role: 'assistant' })).not.toHaveProperty('submissionId')
    expect(storedHistory({ role: 'user', content: 'Book it', submission_id: 'mine' })).not.toHaveProperty('submissionId')
    const http = vi.fn(async () => ({ messages: [row] }))
    const messages = await new GatewayInbox(() => null, () => http as never).messages(result('a'))
    expect(messages[0]?.submissionId).toBe('mine')
  })
})

describe('another gateway or person', () => {
  it('keeps each gateway’s words apart', async () => {
    ;(await page('work').open('a')).write('for work')
    expect((await page('home').open('a')).draft).toBe('')
    expect((await page('work').open('a')).draft).toBe('for work')
  })

  it.each([
    ['taken', (submit: ReturnType<typeof held<string | null>>) => submit.resolve(null)],
    ['refused', (submit: ReturnType<typeof held<string | null>>) => submit.reject(new GatewayRPCError(4029, 'No room.', 'queue_full'))],
    ['unanswered', (submit: ReturnType<typeof held<string | null>>) => submit.reject(timedOut())]
  ])('keeps a reply in doubt when it’s %s only after you left the gateway', async (_, answer) => {
    const submit = held<string | null>()
    const { backend, inbox, open } = page()
    backend.submitting = () => submit.promise
    const chat = await open('a')
    chat.write('Book it')
    void chat.send()
    await settle()
    inbox.clear()
    const kept = onDisk()
    answer(submit)
    await settle()
    expect(onDisk()).toBe(kept)
    expect(onDisk('home')).toBeNull()
    expect((await open('a')).undelivered).toEqual([{ id: backend.sent[0]!.id, text: 'Book it' }])
    expect(backend.sent).toHaveLength(1)
  })

  it('keeps words while a sign-in is expired, and deletes only that gateway’s on signing out', async () => {
    const work = page('work')
    const chat = await work.open('a')
    chat.write('private')
    ;(await page('home').open('a')).write('other')
    work.inbox.clear()
    expect((await page('work').open('a')).draft).toBe('private')
    await GatewayStore.wipe('work', offlineCache)
    chat.write('typed too late')
    expect(onDisk()).toBeNull()
    expect((await page('work').open('a')).draft).toBe('')
    expect((await page('home').open('a')).draft).toBe('other')
  })

  it('follows the gateway itself: leaving keeps them, signing out deletes them', async () => {
    const start = () => {
      const model = new GatewayModel({
        summary: { id: 'work', name: 'Work', address: 'https://hermes.example.com', signedIn: true },
        makeLink: () => new FakeLink(),
        http: fakeHTTP({}),
        sharedStore: fakeSharedStore(),
        cache: new OfflineCache('inbox-reply-keeps')
      })
      const detach = attachFeatures(model)
      vi.spyOn(model, 'stop').mockImplementation(() => detach.splice(0).forEach((off) => off()))
      return { model, inbox: routineInbox(model) }
    }
    const first = start()
    first.inbox.open(result('a')).write('private')
    first.model.events.emit('agentMoved', { from: 'atlas', to: 'nova' })
    first.model.stop()
    const second = start()
    const chat = second.inbox.open(result('a', 'nova'))
    expect(chat.draft).toBe('private')
    await second.model.forget()
    chat.write('too late')
    expect(onDisk()).toBeNull()
  })

  it.each(['taken', 'refused'])('brings nothing back when a reply is %s after signing out', async (how) => {
    const submit = held<string | null>()
    const { backend, inbox, open } = page()
    backend.submitting = () => submit.promise
    const chat = await open('a')
    chat.write('private')
    void chat.send()
    await settle()
    inbox.clear()
    await GatewayStore.wipe('work', offlineCache)
    if (how === 'taken') submit.resolve(null)
    else submit.reject(new GatewayRPCError(4029, 'No room.', 'queue_full'))
    await settle()
    expect(onDisk()).toBeNull()
  })

  it('neither reads nor writes once the browser is somebody else’s', async () => {
    local.set(ownerKey, 'ana')
    local.bind('ana')
    const { open } = page()
    const chat = await open('a')
    window.localStorage.setItem('usualbot.' + ownerKey, 'ben')
    const theirs = JSON.stringify({ 'atlas/b': { draft: 'Ben’s', undelivered: [], at: 1 } })
    window.localStorage.setItem('usualbot.' + routineRepliesKey('work'), theirs)
    chat.write('Ana’s')
    expect((await open('b')).draft).toBe('')
    expect(onDisk()).toBe(theirs)
  })

  it('keeps the demo’s words in the page', async () => {
    const { open } = page(null)
    ;(await open('a')).write('hello')
    await open('b')
    expect((await open('a')).draft).toBe('hello')
    expect(window.localStorage).toHaveLength(0)
  })
})

describe('two tabs', () => {
  it('keep each other’s results and replies in doubt', async () => {
    const [one, two] = [page(), page()]
    const [first, second] = [await one.open('a'), await two.open('a')]
    one.backend.submitting = async () => { throw timedOut() }
    first.write('from one')
    await first.send()
    second.write('from two')
    ;(await two.open('b')).write('b')
    const after = page()
    const chat = await after.open('a')
    expect(chat.draft).toBe('from two')
    expect(chat.undelivered).toEqual([{ id: one.backend.sent[0]!.id, text: 'from one' }])
    expect((await after.open('b')).draft).toBe('b')
  })

  it('don’t bring back one the other dismissed', async () => {
    const id = await leaveMidSubmit()
    const [first, second] = [await page().open('a'), await page().open('a')]
    first.dismiss(id)
    second.write('more')
    expect((await page().open('a')).undelivered).toEqual([])
  })
})

describe('what’s kept', () => {
  it('follows a renamed Bot, and goes with a deleted one', async () => {
    const id = await leaveMidSubmit()
    const { inbox, open } = page()
    ;(await open('a')).write('more')
    await open('b')
    inbox.renameBot('atlas', 'nova')
    const moved = await open('a', 'nova')
    expect(moved.draft).toBe('more')
    expect(moved.undelivered).toEqual([{ id, text: 'Book it' }])
    moved.write('and more')
    expect((await page().open('a', 'nova')).draft).toBe('and more')
    expect((await page().open('a')).draft).toBe('')
    inbox.forgetBot('nova')
    moved.write('too late')
    expect(onDisk()).toBeNull()
  })

  it('drops the oldest drafts over the limit, never a reply in doubt', () => {
    const now = vi.spyOn(Date, 'now')
    const keeps = new ReplyKeeps('work')
    now.mockReturnValue(1)
    keeps.save('atlas/doubt', { draft: '', undelivered: [{ id: 'x', text: 'Book it' }] })
    for (let index = 0; index < keptRepliesLimit + 1; index++) {
      now.mockReturnValue(index + 2)
      keeps.save(`atlas/${index}`, { draft: 'words', undelivered: [] })
    }
    expect(Object.keys(JSON.parse(onDisk()!) as object)).toHaveLength(keptRepliesLimit)
    expect(keeps.read('atlas/doubt').undelivered).toHaveLength(1)
    expect(keeps.read('atlas/1').draft).toBe('')
    expect(keeps.read(`atlas/${keptRepliesLimit}`).draft).toBe('words')
  })

  it.each(['not json', '[]', '{"atlas/a":7}', '{"atlas/a":{"draft":3,"undelivered":[null,{"id":"x"},{"text":"y"}]}}'])('ignores a broken entry: %s', async (broken) => {
    window.localStorage.setItem('usualbot.' + routineRepliesKey('work'), broken)
    const chat = await page().open('a')
    expect([chat.draft, chat.undelivered]).toEqual(['', []])
  })

  it('stays in the page when the browser refuses storage', async () => {
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => { throw new Error('refused') })
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('refused') })
    vi.spyOn(Storage.prototype, 'removeItem').mockImplementation(() => { throw new Error('refused') })
    const { backend, open } = page()
    backend.submitting = async () => { throw timedOut() }
    const chat = await open('a')
    chat.write('Book it')
    await chat.send()
    chat.write('newer')
    await open('b')
    const again = await open('a')
    expect(again.draft).toBe('newer')
    expect(again.undelivered).toEqual([{ id: backend.sent[0]!.id, text: 'Book it' }])
    expect(again.isUnsaved).toBe(true)
    expect(backend.sent).toHaveLength(1)
  })

  it.each([
    ['full', ['setItem']],
    ['refused from then on', ['getItem', 'setItem', 'removeItem']]
  ] as const)('sends nothing when storage is %s and a reload would offer it as unsent', async (_, calls) => {
    const { backend, open } = page()
    const chat = await open('a')
    chat.write('Book it')
    for (const call of calls) vi.spyOn(Storage.prototype, call).mockImplementation(() => { throw new Error('no') })
    await chat.send()
    expect(backend.sent).toEqual([])
    expect(chat.draft).toBe('Book it')
    expect(chat.problem).toContain('wasn’t sent')
    expect(shown(chat)).toEqual(['Two papers'])
    vi.restoreAllMocks()
    expect((await page().open('a')).draft).toBe('Book it')
    await chat.send()
    expect(backend.sent).toMatchObject([{ text: 'Book it' }])
    expect(chat.problem).toBeNull()
    expect(onDisk()).toBeNull()
  })

  it('sends nothing with full storage that never took the words either', async () => {
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('full') })
    const { backend, open } = page()
    const chat = await open('a')
    chat.write('Book it')
    await chat.send()
    expect(backend.sent).toEqual([])
    expect([chat.draft, chat.isUnsaved]).toEqual(['Book it', true])
  })

  it('says so while newer words aren’t kept, and stops once they are', async () => {
    const { open } = page()
    const chat = await open('a')
    chat.write('one')
    expect(chat.isUnsaved).toBe(false)
    const full = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('full') })
    chat.write('one two')
    expect(chat.isUnsaved).toBe(true)
    full.mockRestore()
    chat.write('one two three')
    expect(chat.isUnsaved).toBe(false)
  })

  it('never warns in the demo', async () => {
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('full') })
    const { backend, open } = page(null)
    const chat = await open('a')
    chat.write('hello')
    expect(chat.isUnsaved).toBe(false)
    await chat.send()
    expect(backend.sent).toHaveLength(1)
  })

  it('is written at the next change after a full storage refused it', async () => {
    const { open } = page()
    const chat = await open('a')
    const full = vi.spyOn(Storage.prototype, 'setItem').mockImplementationOnce(() => { throw new Error('full') })
    chat.write('one')
    expect(onDisk()).toBeNull()
    full.mockRestore()
    chat.write('one two')
    expect((await page().open('a')).draft).toBe('one two')
  })
})
