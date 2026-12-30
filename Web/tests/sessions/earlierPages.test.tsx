// @vitest-environment jsdom
/** Reading older pages of an earlier chat for Find: how far it goes, stopping, failing, and another chat in between. */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { searchPages, useEarlierPages } from '@/features/thread/useEarlierPages'
import type { EarlierTranscript } from '@/model/chat/earlierChat'
import type { TranscriptItem } from '@/model/chat/transcriptItem'
import { makeContact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'

const pages = vi.hoisted(() => ({ first: vi.fn(), before: vi.fn() }))
vi.mock('@/model/chat/freshChat', () => ({ readEarlierChat: pages.first, readOlderMessages: pages.before }))

const said = (id: number): TranscriptItem => ({ id, content: { kind: 'assistant', text: `m${id}` }, rowId: null, reactions: [], date: null })
/** Each page is one message; the chat starts at `start`. */
const older = (from: EarlierTranscript, start = -99): EarlierTranscript => {
  const id = from.items[0].id - 1
  return { items: [said(id), ...from.items], isCut: id > start, ...(id > start && { nextCursor: `c${id}` }) }
}
const gateway = { isDemo: false, onlineLink: {} } as unknown as GatewayModel
const contact = makeContact({ id: 'scout', name: 'Scout' })
let root: Root
let read: ReturnType<typeof useEarlierPages>
function Probe({ id }: { id: string }) {
  read = useEarlierPages(gateway, contact, { id, endedAt: 0, startedAt: null, preview: null })
  return null
}
const open = (id: string) => act(async () => root.render(<Probe id={id} />))
const ids = () => read.transcript?.items.map((item) => item.id)
const has = (id: number) => (items: readonly TranscriptItem[]) => items.some((item) => item.id === id)

beforeEach(async () => {
  ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true
  pages.first.mockReset().mockImplementation(async () => ({ items: [said(0)], isCut: true, nextCursor: 'c0' }))
  pages.before.mockReset().mockImplementation(async (_model, _contact, _chat, from: EarlierTranscript) => older(from))
  root = createRoot(document.body.appendChild(document.createElement('div')))
  await open('old')
})
afterEach(() => {
  act(() => root.unmount())
  document.body.replaceChildren()
})

/** Holds the next page back until it's let go. */
function hold() {
  let go = () => {}
  pages.before.mockImplementationOnce((_model, _contact, _chat, from: EarlierTranscript) => new Promise((resolve) => (go = () => resolve(older(from)))))
  return () => act(async () => go())
}

it('stops at the page with a match', async () => {
  await act(async () => read.older!.search(has(-3)))
  expect(ids()).toEqual([-3, -2, -1, 0])
  expect(read.older).toMatchObject({ searching: false, hasMore: true, problem: null })
})

it('reads only so many pages at once, then goes on from there when asked', async () => {
  await act(async () => read.older!.search(() => false))
  expect(pages.before).toHaveBeenCalledTimes(searchPages)
  expect(read.older).toMatchObject({ searching: false, hasMore: true })
  await act(async () => read.older!.search(has(-searchPages - 1)))
  expect(ids()?.[0]).toBe(-searchPages - 1)
})

it('ends at the start of the chat, and tells it from a missing cursor', async () => {
  pages.before.mockImplementation(async (_model, _contact, _chat, from: EarlierTranscript) => older(from, -2))
  await act(async () => read.older!.search(() => false))
  expect(read.older).toMatchObject({ hasMore: false, isCutOff: false, searching: false })
  await open('other')
  pages.before.mockImplementation(async (_model, _contact, _chat, from: EarlierTranscript) => ({ items: from.items, isCut: true }))
  await act(async () => read.older!.search(() => false))
  expect(read.older).toMatchObject({ hasMore: false, isCutOff: true })
})

it('keeps what it read when stopped, drops the late page, and doesn’t ask for that page twice', async () => {
  pages.before.mockImplementationOnce(async (_model, _contact, _chat, from: EarlierTranscript) => older(from))
  const letGo = hold()
  await act(async () => read.older!.search(has(-2)))
  expect(read.older?.searching).toBe(true)
  act(() => read.older!.stop())
  expect(ids()).toEqual([-1, 0])
  await act(async () => read.older!.search(has(-2)))
  await letGo()
  expect(ids()).toEqual([-2, -1, 0])
  expect(pages.before).toHaveBeenCalledTimes(2)
})

it('drops a page that comes after another chat was opened', async () => {
  const letGo = hold()
  await act(async () => read.older!.search(() => false))
  await open('other')
  await letGo()
  expect(ids()).toEqual([0])
  expect(read.older?.searching).toBe(false)
})

it('keeps the pages before a failure, and tries that one again', async () => {
  pages.before.mockImplementationOnce(async (_model, _contact, _chat, from: EarlierTranscript) => older(from)).mockRejectedValueOnce(new Error('no room left'))
  await act(async () => read.older!.search(has(-2)))
  expect(ids()).toEqual([-1, 0])
  expect(read.older?.problem).toContain('no room left')
  await act(async () => read.older!.load())
  expect(ids()).toEqual([-2, -1, 0])
  expect(read.older?.problem).toBeNull()
})
