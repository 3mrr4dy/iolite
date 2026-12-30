// @vitest-environment jsdom
import { act, useRef } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, type MockInstance, vi } from 'vitest'
import { arrivals, copyOver, type Shown, useArrivalMotion } from '@/features/thread/arrivalMotion'
import type { TranscriptItem } from '@/model/chat/transcriptItem'

const item = (id: number, kind: 'user' | 'assistant' = 'assistant'): TranscriptItem => ({ id, content: { kind, text: `m${id}` }, rowId: null, reactions: [], date: null })
const shown = (items: TranscriptItem[], more: Partial<Shown> = {}): Shown => ({ load: 1, items, sent: items.filter((one) => one.content.kind === 'user').length, hasOutbox: false, ...more })

describe('arrivals', () => {
  const before = shown([item(1, 'user'), item(2)])

  it('raises your message and settles a reply', () => {
    expect(arrivals(before, shown([...before.items, item(3, 'user'), item(4)]))).toEqual([
      { id: 3, motion: 'rise' },
      { id: 4, motion: 'settle' }
    ])
  })

  it('raises the first message of an empty chat', () => {
    expect(arrivals(shown([]), shown([item(0, 'user')]))).toEqual([{ id: 0, motion: 'rise' }])
  })

  it.each([
    ['opening', null, before],
    ['a reload', before, shown([...before.items, item(3)], { load: 2 })],
    ['another copy of the transcript', before, shown([item(7), item(8)])],
    ['catching up', before, shown([...before.items, item(3), item(4), item(5), item(6), item(7)])],
    ['messages going away', before, shown([item(1, 'user')])]
  ])('leaves %s still', (_, from, to) => {
    expect(arrivals(from, to)).toEqual([])
  })

  it('leaves a message still when it was on screen while it was sent', () => {
    const items = [...before.items, item(3, 'user')]
    expect(arrivals({ ...before, sent: 2 }, shown(items))).toEqual([])
    expect(arrivals({ ...before, hasOutbox: true }, shown(items))).toEqual([])
  })
})

describe('copyOver', () => {
  const place = { left: 10, top: 20, width: 71.994, height: 40 } as DOMRect
  let drawnWidth: MockInstance<() => DOMRect>

  beforeEach(() => {
    drawnWidth = vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect')
    document.head.innerHTML = `<style>
      .message-text, .line { letter-spacing: 0.2px; line-height: 22px }
      .session-pane .message-text { letter-spacing: normal; line-height: 24px; border-radius: 16px !important }
      .session-pane .line { letter-spacing: normal; line-height: 26px }
    </style>`
    document.body.innerHTML = `<div class="session-pane" style="--user-bubble: #262626; --user-bubble-ink: #f0f0f0"><div class="message-text" style="border-radius: 19px"><span dir="rtl" class="line">عاااووو</span></div></div>`
  })
  afterEach(() => {
    drawnWidth.mockRestore()
    document.head.innerHTML = ''
    document.body.innerHTML = ''
  })
  const words = () => document.querySelector<HTMLElement>('.session-pane .message-text')!

  it('keeps how the conversation draws the words, outside it', () => {
    drawnWidth.mockReturnValue(place)
    const copy = copyOver(words(), place)
    expect(copy.parentElement).toBe(document.body)
    expect(copy.textContent).toBe('عاااووو')
    const drawn = getComputedStyle(copy)
    expect([drawn.letterSpacing, drawn.lineHeight, drawn.borderRadius]).toEqual(['normal', '24px', '16px'])
    expect([drawn.getPropertyValue('--user-bubble'), drawn.getPropertyValue('--user-bubble-ink')]).toEqual(['#262626', '#f0f0f0'])
    const line = getComputedStyle(copy.firstElementChild!)
    expect([line.letterSpacing, line.lineHeight]).toEqual(['normal', '26px'])
  })

  it('is never narrower than the bubble on a zoomed page', () => {
    // WebKit at 150%: a width set in px goes down to 1/64 of a drawn pixel, a notch of 1/96 px here.
    drawnWidth.mockImplementation(function (this: HTMLElement) {
      return { width: Math.floor(parseFloat(this.style.width) * 96) / 96 } as DOMRect
    })
    // 6913 notches, as a float that falls just short of them.
    const bubble = { ...place, width: 6913 / 96 - 1e-6 } as DOMRect
    const { width } = copyOver(words(), bubble).getBoundingClientRect()
    expect(width).toBeCloseTo(bubble.width, 4)
  })
})

describe('useArrivalMotion', () => {
  const animated: string[] = []
  const glide = vi.fn()
  let root: Root

  function Rows({ now, card = false, unsent = [], reduced = false, follows = true }: { now: Shown; card?: boolean; unsent?: string[]; reduced?: boolean; follows?: boolean }) {
    const content = useRef<HTMLDivElement>(null)
    useArrivalMotion({ ...now, content, follows, reduced, glideToEnd: glide })
    return (
      <div ref={content}>
        {now.items.map(({ id }) => (
          <div key={id} id={`row${id}`} data-row-id={id} />
        ))}
        {unsent.map((id) => (
          <div key={id} id={id} data-outbox-row />
        ))}
        <div data-row-live>{card && <div id="card" />}</div>
      </div>
    )
  }
  const show = (props: Parameters<typeof Rows>[0]) => act(() => root.render(<Rows {...props} />))

  beforeEach(() => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    vi.stubGlobal('CSS', { supports: () => true })
    Object.defineProperty(document, 'visibilityState', { configurable: true, value: 'visible' })
    Element.prototype.animate = function (this: Element) {
      animated.push(this.id)
      return {} as Animation
    }
    root = createRoot(document.createElement('div'))
  })
  afterEach(() => {
    act(() => root.unmount())
    Reflect.deleteProperty(Element.prototype, 'animate')
    Reflect.deleteProperty(document, 'visibilityState')
    vi.unstubAllGlobals()
    animated.length = 0
    glide.mockClear()
  })

  const first = shown([item(1)])
  const next = shown([item(1), item(2)])

  it('plays once for what arrives, and never for what was there on opening', () => {
    show({ now: first, card: true })
    expect(animated).toEqual([])
    show({ now: next, card: true })
    show({ now: next, card: true })
    expect(animated).toEqual(['row2'])
    expect(glide).toHaveBeenCalledTimes(1)
  })

  it('settles a card that appears without a new item', () => {
    show({ now: first })
    show({ now: first, card: true })
    expect(animated).toEqual(['card'])
  })

  it('raises a message that waits to be sent once, and not the ones waiting on opening', () => {
    const waiting = { ...first, hasOutbox: true }
    show({ now: waiting, unsent: ['old'] })
    show({ now: waiting, unsent: ['old', 'new'] })
    expect(new Set(animated)).toEqual(new Set(['new']))
    animated.length = 0
    show({ now: waiting, unsent: ['old', 'new'] })
    expect(animated).toEqual([])
  })

  it('leaves the scroll alone while you read further up', () => {
    show({ now: first, follows: false })
    show({ now: next, follows: false })
    expect(glide).not.toHaveBeenCalled()
  })

  it('stays still with reduced motion', () => {
    show({ now: first, reduced: true })
    show({ now: next, card: true, reduced: true })
    expect(animated).toEqual([])
    expect(glide).not.toHaveBeenCalled()
  })
})
