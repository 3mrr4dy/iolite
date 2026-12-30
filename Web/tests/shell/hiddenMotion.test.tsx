// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { panelSlide, type Slide, useSlide } from '@/features/shell/slide'
import { playOrder } from '@/features/sidebar/sidebarMotion'

vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)

let hidden = false
let root: Root | null = null
let slide: Slide
const animate = vi.fn(() => ({ cancel: vi.fn(), onfinish: null }) as unknown as Animation)
const original = Element.prototype.animate

beforeEach(() => {
  hidden = false
  animate.mockClear()
  Element.prototype.animate = animate
  vi.spyOn(document, 'hidden', 'get').mockImplementation(() => hidden)
})
afterEach(() => {
  act(() => root?.unmount())
  root = null
  Element.prototype.animate = original
  vi.restoreAllMocks()
})

function Panel({ open }: { open: string | null }) {
  slide = useSlide(open, panelSlide, { slidesBetween: false, onBack: () => {} })
  return slide.shown && <div ref={slide.page} />
}

function openThenClose(hides: boolean) {
  root = createRoot(document.createElement('div'))
  act(() => root?.render(<Panel open="forge" />))
  hidden = hides
  act(() => root?.render(<Panel open={null} />))
}

it('takes a closed panel down at once in a hidden page, whose animations never end', () => {
  openThenClose(true)
  expect(slide.shown).toBeNull()
  expect(animate).not.toHaveBeenCalled()
})

it('slides it away, still mounted, in a visible page', () => {
  openThenClose(false)
  expect(slide).toMatchObject({ shown: 'forge', leaving: true })
  expect(animate).toHaveBeenCalledOnce()
})

it.each([
  [true, 0],
  [false, 1]
])('animates a reordered list only where it can be seen (hidden: %s)', (isHidden, times) => {
  const list = document.createElement('div')
  list.innerHTML = '<div data-place="forge"></div>'
  vi.spyOn(list.firstElementChild!, 'getBoundingClientRect').mockReturnValue(new DOMRect(0, 60, 200, 50))
  hidden = isHidden
  playOrder(list, new Map([['forge', new DOMRect(0, 0, 200, 50)]]))
  expect(animate).toHaveBeenCalledTimes(times)
})
