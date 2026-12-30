// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { ShellProvider, type ShellUI } from '@/features/shell/ShellContext'
import { EarlierChatReader, findPause } from '@/features/thread/EarlierChatReader'
import type { OlderMessages } from '@/features/thread/useEarlierPages'
import type { TranscriptItem } from '@/model/chat/transcriptItem'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => {}, removeEventListener: () => {} })) as unknown as typeof window.matchMedia
})

const earlier = { id: 'old', endedAt: Date.UTC(2026, 11, 8), startedAt: null, preview: null }
const said = (id: number, text: string): TranscriptItem => ({ id, content: { kind: 'assistant', text }, rowId: null, reactions: [], date: null })
let root: Root
beforeEach(() => {
  ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true
  Element.prototype.scrollIntoView = vi.fn()
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(() => {
  act(() => root.unmount())
  document.body.replaceChildren()
})
const show = (items: TranscriptItem[], older: OlderMessages | null, query: string) =>
  act(async () => root.render(<ShellProvider value={{ isPhone: false } as ShellUI}><TooltipProvider><EarlierChatReader earlier={earlier} transcript={{ items, isCut: true }} botName="Atlas" accent="red" title={null} initialQuery={query} older={older} /></TooltipProvider></ShellProvider>))
const older = (patch: Partial<OlderMessages> = {}): OlderMessages => ({ hasMore: true, isCutOff: false, loading: false, searching: false, problem: null, load: vi.fn(), search: vi.fn(), stop: vi.fn(), ...patch })
const button = (name: string) => [...document.querySelectorAll('button')].find((item) => item.textContent === name)

it('keeps Find on the same message when older matches arrive above it', async () => {
  await show([said(5, 'trip one'), said(6, 'trip two')], older(), 'trip')
  expect(document.body.textContent).toContain('1 of 2')
  await show([said(-1, 'older trip'), said(5, 'trip one'), said(6, 'trip two')], older(), 'trip')
  expect(document.body.textContent).toContain('2 of 3')
  expect(document.querySelector('[aria-current=true]')?.textContent).toContain('trip one')
})

it('looks further back by itself once for a query with no match, and still loads a page by hand', async () => {
  const more = older()
  await show([said(5, 'hello')], more, 'النسخه')
  expect(more.search).toHaveBeenCalledOnce()
  const found = vi.mocked(more.search).mock.calls[0][0]
  expect(found([said(-1, 'تأكيد النُّسخة')])).toBe(true)
  expect(found([said(-1, 'تأكيد')])).toBe(false)
  // Ended without a match: it waits to be asked.
  await show([said(-1, 'more'), said(5, 'hello')], more, 'النسخه')
  expect(more.search).toHaveBeenCalledOnce()
  act(() => button('Keep Looking')!.click())
  expect(more.search).toHaveBeenCalledTimes(2)
  act(() => button('Load Older Messages')!.click())
  expect(more.load).toHaveBeenCalledOnce()
})

const type = (text: string) =>
  act(async () => {
    const field = document.querySelector('input')!
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(field, text)
    field.dispatchEvent(new Event('input', { bubbles: true }))
  })

it('neither moves the chat nor looks further back until typing pauses, and typing ends a search', async () => {
  vi.useFakeTimers()
  try {
    const more = older()
    await show([said(5, 'a trip')], more, '')
    await type('tri')
    await act(() => vi.advanceTimersByTimeAsync(findPause - 1))
    await type('trip')
    await act(() => vi.advanceTimersByTimeAsync(findPause - 1))
    expect(Element.prototype.scrollIntoView).not.toHaveBeenCalled()
    await act(() => vi.advanceTimersByTimeAsync(1))
    expect(Element.prototype.scrollIntoView).toHaveBeenCalledOnce()
    await type('trips')
    expect(more.search).not.toHaveBeenCalled()
    await act(() => vi.advanceTimersByTimeAsync(findPause))
    expect(more.search).toHaveBeenCalledOnce()
    vi.mocked(more.stop).mockClear()
    await type('')
    expect(more.stop).toHaveBeenCalledOnce()
    await act(() => vi.advanceTimersByTimeAsync(findPause))
    expect(more.search).toHaveBeenCalledOnce()
  } finally {
    vi.useRealTimers()
  }
})

it('goes from the oldest match to the nearest older one', async () => {
  const more = older()
  await show([said(5, 'trip five')], more, 'trip')
  act(() => document.querySelector<HTMLButtonElement>('button[aria-label="Previous match"]')!.click())
  expect(more.search).toHaveBeenCalledOnce()
  await show([said(5, 'trip five')], { ...more, searching: true }, 'trip')
  expect(button('Stop')).toBeTruthy()
  await show([said(-2, 'trip far'), said(-1, 'trip near'), said(5, 'trip five')], more, 'trip')
  expect(document.querySelector('[aria-current=true]')?.textContent).toContain('trip near')
})

it('doesn’t call it the start of the chat when the gateway gave no way further back', async () => {
  await show([said(5, 'hello')], older({ hasMore: false, isCutOff: true }), 'trip')
  expect(document.body.textContent).toContain('can’t load the rest')
  expect(document.body.textContent).not.toContain('This is the start')
})

it('ignores presses while loading, and offers a failed page again beside why', async () => {
  const busy = older({ loading: true })
  await show([said(5, 'hello')], busy, '')
  act(() => button('Loading older messages…')!.click())
  expect(busy.load).not.toHaveBeenCalled()
  const failed = older({ problem: 'Couldn’t load older messages: offline' })
  await show([said(5, 'hello')], failed, '')
  expect(document.querySelector('[role=alert]')?.textContent).toContain('offline')
  act(() => button('Try Again')!.click())
  expect(failed.load).toHaveBeenCalledOnce()
})
