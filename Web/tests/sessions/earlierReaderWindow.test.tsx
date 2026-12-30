// @vitest-environment jsdom
/** A long earlier chat: only part of it is in the page, while Find, Copy and position cover all of it. */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { ShellProvider, type ShellUI } from '@/features/shell/ShellContext'
import { EarlierChatReader, mountedMost, mountedStep } from '@/features/thread/EarlierChatReader'
import type { OlderMessages } from '@/features/thread/useEarlierPages'
import type { TranscriptItem } from '@/model/chat/transcriptItem'

const copied = vi.hoisted(() => vi.fn(async (_text: string) => true))
vi.mock('@/features/shell/chatLinks', async (original) => ({ ...(await original<object>()), copyText: copied }))
vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => {}, removeEventListener: () => {} })) as unknown as typeof window.matchMedia
})

const earlier = { id: 'old', endedAt: Date.UTC(2026, 11, 8), startedAt: null, preview: null }
/** Messages `from` up to `to`, each named by its ID. */
const chat = (from: number, to: number, words: Record<number, string> = {}): TranscriptItem[] =>
  Array.from({ length: to - from }, (_, at) => ({ id: from + at, content: { kind: 'assistant', text: words[from + at] ?? `line #${from + at}.` }, rowId: null, reactions: [], date: null }))
const older: OlderMessages = { hasMore: true, isCutOff: false, loading: false, searching: false, problem: null, load: vi.fn(), search: vi.fn(), stop: vi.fn() }

let root: Root
const scrolled = vi.fn()
/** A row's height; the list starts at 0 less what's scrolled. */
const height = 50
let scroller: HTMLElement
beforeEach(() => {
  ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true
  scrolled.mockReset()
  copied.mockClear()
  Element.prototype.scrollIntoView = function (this: Element) {
    scrolled(this.textContent)
  }
  scroller = document.body.appendChild(document.createElement('div'))
  scroller.style.overflowY = 'auto'
  vi.spyOn(Element.prototype, 'getBoundingClientRect').mockImplementation(function (this: Element) {
    if (this === scroller) return { top: 0, bottom: 600 } as DOMRect
    const at = rows().indexOf(this as HTMLElement)
    return { top: Math.max(0, at) * height - scroller.scrollTop, bottom: 0 } as DOMRect
  })
  root = createRoot(scroller)
})
afterEach(() => {
  act(() => root.unmount())
  document.body.replaceChildren()
  vi.restoreAllMocks()
})
const show = (items: TranscriptItem[], query = '', more: OlderMessages | null = null) =>
  act(async () => root.render(<ShellProvider value={{ isPhone: false } as ShellUI}><TooltipProvider><EarlierChatReader earlier={earlier} transcript={{ items, isCut: false }} botName="Atlas" accent="red" title={null} initialQuery={query} older={more} /></TooltipProvider></ShellProvider>))
const list = () => scroller.querySelector<HTMLElement>('[role=group]')!
const rows = () => [...(list()?.children ?? [])] as HTMLElement[]
const row = (id: number) => rows().find((item) => item.textContent?.includes(`#${id}.`))
const press = (name: string) =>
  act(async () => [...document.querySelectorAll('button')].find((item) => item.textContent === name || item.getAttribute('aria-label') === name)!.click())
const has = (name: string) => [...document.querySelectorAll('button')].some((item) => item.textContent === name)

it('goes to a match far away with messages around it, and copies the whole chat', async () => {
  await show(chat(0, 3000, { 1500: 'تأكيد النُّسخة', 2999: 'النسخة الأخيرة' }), 'النسخه')
  expect(rows()).toHaveLength(mountedMost)
  expect(scrolled).toHaveBeenLastCalledWith('تأكيد النُّسخة')
  expect(row(1499)).toBeTruthy()
  expect(row(1501)).toBeTruthy()
  expect(list().getAttribute('aria-label')).toBe('Messages 1401 to 1600 of 3000')
  await press('Next match')
  expect(document.body.textContent).toContain('2 of 2')
  expect(scrolled).toHaveBeenLastCalledWith('النسخة الأخيرة')
  expect(rows()).toHaveLength(mountedMost)
  await press('Copy Markdown')
  expect(copied.mock.calls[0][0]).toContain('line #0.')
  expect(copied.mock.calls[0][0]).toContain('line #2998.')
})

it('moves through a long chat with the message you were at kept in place, and the focus on it', async () => {
  await show(chat(0, 450))
  scroller.scrollTop = 9600
  const before = row(199)!.getBoundingClientRect().top
  await press('Show Later Messages')
  expect(rows()).toHaveLength(mountedMost)
  expect(row(199)!.getBoundingClientRect().top).toBe(before)
  expect(document.activeElement).toBe(row(199))
  await press('Go to Newest')
  expect(row(449)).toBe(document.activeElement)
  expect(has('Show Later Messages')).toBe(false)
  const first = row(250)!.getBoundingClientRect().top
  await press('Show Earlier Messages')
  expect(row(250)!.getBoundingClientRect().top).toBe(first)
  await press('Go to Oldest')
  expect(row(0)).toBe(document.activeElement)
  expect(has('Show Earlier Messages')).toBe(false)
})

it('shows some of the older messages that arrive while you read the oldest, without moving it', async () => {
  await show(chat(0, 500), '', older)
  const before = row(0)!.getBoundingClientRect().top
  await show(chat(-500, 500), '', older)
  expect(rows()).toHaveLength(mountedMost)
  expect(row(-mountedStep)).toBeTruthy()
  expect(row(0)!.getBoundingClientRect().top).toBe(before)
})

it('keeps what you read in the page when older messages arrive further up', async () => {
  await show(chat(0, 500), '', older)
  scroller.scrollTop = 150 * height
  await show(chat(-500, 500), '', older)
  expect(row(150)!.getBoundingClientRect().top).toBe(0)
  expect(has('Show Earlier Messages')).toBe(true)
})

it('has no paging in a short chat', async () => {
  await show(chat(0, mountedMost))
  expect(rows()).toHaveLength(mountedMost)
  expect(has('Show Later Messages')).toBe(false)
  expect(list().getAttribute('aria-label')).toBe('Messages')
})
