// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import type { useStickToBottom } from 'use-stick-to-bottom'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { useReadingPlace } from '@/features/thread/readingPlace'

const page = document.createElement('div')
const glides = { current: false }
const follow = vi.fn()
const state = { isAtBottom: true, scrollDifference: 129, scrollTop: 0, targetScrollTop: 129 }
const stick = { state, scrollToBottom: follow, stopScroll: () => { state.isAtBottom = false }, contentRef: () => {} } as unknown as ReturnType<typeof useStickToBottom>
let root: Root

function Chat({ live, reduced }: { live: boolean; reduced: boolean }) {
  const { contentRef } = useReadingPlace(stick, { load: 1, reduced, glides, onGrowthBelow: () => {} })
  return <div ref={contentRef}><div data-row-live="">{live && <p>Working</p>}</div>{!live && <p>Final answer</p>}</div>
}

function render(live: boolean, reduced = false) {
  act(() => root.render(<Chat live={live} reduced={reduced} />))
}

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  // No resize notification when the final answer replaces a larger work row.
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} })
  vi.useFakeTimers()
  page.scrollTop = 0
  state.scrollTop = 0
  state.isAtBottom = true
  state.scrollDifference = 129
  follow.mockClear()
  root = createRoot(page)
  render(true)
})

afterEach(() => {
  act(() => root.unmount())
  vi.restoreAllMocks()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

it.each([false, true])('finishes following a shorter reply once, reduced motion %s', (reduced) => {
  render(false, reduced)
  vi.runAllTimers()
  expect(follow).toHaveBeenCalledExactlyOnceWith({ animation: reduced ? 'instant' : 'smooth', preserveScrollPosition: true })
})

it.each(['away', 'wheel', 'new reply', 'settled', 'closed'])('leaves the reading position alone when %s', (cause) => {
  if (cause === 'away') state.isAtBottom = false
  render(false)
  vi.advanceTimersToNextFrame()
  if (cause === 'wheel') {
    Object.defineProperty(page, 'scrollTop', { value: 60, configurable: true, writable: true })
    page.dispatchEvent(new WheelEvent('wheel', { deltaY: -40 }))
  }
  if (cause === 'new reply') render(true)
  if (cause === 'settled') state.scrollDifference = 1
  if (cause === 'closed') act(() => root.render(null))
  vi.runAllTimers()
  expect(follow).not.toHaveBeenCalled()
})

it('settles a covered window without waiting for an animation frame', () => {
  vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)
  render(false)
  expect(state.scrollTop).toBe(129)
  expect(follow).not.toHaveBeenCalled()
})

it.each([true, false])('on return honors whether the user was following the reply (%s)', (following) => {
  const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)
  state.isAtBottom = following
  document.dispatchEvent(new Event('visibilitychange'))
  expect(state.scrollTop).toBe(0)
  hidden.mockReturnValue(false)
  document.dispatchEvent(new Event('visibilitychange'))
  expect(state.scrollTop).toBe(following ? 129 : 0)
})
