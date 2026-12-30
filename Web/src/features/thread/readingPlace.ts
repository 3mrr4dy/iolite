/**
 * What `use-stick-to-bottom` leaves out: your place while you read further up. When the side panel
 * opens or the window is resized the words wrap anew, and the first row you see stays where it was.
 * Rows shrinking near the end don't take you there either. At the end, a reply being written glides
 * up line by line; a chat just opened, or one changing width, stays put.
 */
import { type RefCallback, useCallback, useEffect, useLayoutEffect, useRef } from 'react'
import type { useStickToBottom } from 'use-stick-to-bottom'

type Stick = ReturnType<typeof useStickToBottom>

interface Place {
  row: Element
  /** The row's top, from the top of what you can see. */
  offset: number
  height: number
}

/** Pictures and code settle just after a chat opens: the end keeps up at once until then. */
const openingTime = 500

/** The top of what you can see, below the chat's name when the conversation runs behind it. */
export function visibleTop(scroller: Element): number {
  return scroller.getBoundingClientRect().top + (parseFloat(getComputedStyle(scroller).scrollPaddingTop) || 0)
}

/** The first row in view. The rows are in order, so it takes a few looks however long the chat is. */
export function firstVisible(content: Element, top: number): Place | null {
  const rows = content.children
  let low = 0
  let high = rows.length
  while (low < high) {
    const middle = (low + high) >> 1
    if (rows[middle].getBoundingClientRect().bottom > top) high = middle
    else low = middle + 1
  }
  const row = rows[low]
  if (!row) return null
  const box = row.getBoundingClientRect()
  return { row, offset: box.top - top, height: box.height }
}

/** Where the row's top goes at its new height. One cut off by the top keeps the same part of its words there. */
export function offsetAt(place: Place, height: number): number {
  return place.offset < 0 && place.height > 0 ? (place.offset * height) / place.height : place.offset
}

const liveRows = (content: Element) => [...content.querySelectorAll<HTMLElement>('[data-row-live]')]

/** Whether something inside the conversation, such as a long table, takes this wheel turn up before the conversation does. */
function scrollsInside(target: EventTarget | null, scroller: Element): boolean {
  for (let element = target instanceof Element ? target : null; element && element !== scroller; element = element.parentElement) {
    if (element.scrollTop > 0 && /auto|scroll/.test(getComputedStyle(element).overflowY)) return true
  }
  return false
}

/** Give the conversation's column the `contentRef` this returns, in place of the library's. `place.toEnd` is how far your place is from the end. `glides` is read by the library's `resize` option. */
export function useReadingPlace(stick: Stick, { load, reduced, glides, onGrowthBelow }: { load: number; reduced: boolean; glides: { current: boolean }; onGrowthBelow: () => void }) {
  const place = useRef({ toEnd: 0 })
  const openedAt = useRef(0)
  const latest = useRef({ reduced, onGrowthBelow })
  useEffect(() => {
    latest.current = { reduced, onGrowthBelow }
  })
  useEffect(() => {
    openedAt.current = performance.now()
  }, [load])

  const { contentRef, state, stopScroll, scrollToBottom } = stick
  /** Looks, after each update and before it's painted, for the reply being written giving way to the finished one. */
  const seal = useRef(() => {})
  useLayoutEffect(() => seal.current())
  const attach: RefCallback<HTMLDivElement> = useCallback(
    (content) => {
      const scroller = content?.parentElement
      if (!content || !scroller) return
      let row: Place | null = null
      /** Where this last put the scroll: its scroll event isn't you moving. */
      let placedAt: number | null = null
      let top = scroller.scrollTop
      let width = content.clientWidth
      let liveHeight = 0
      let reading = false
      let rewrapped = false
      let hadLive = false
      /** The finished reply just took the live one's place: a scroll up now is the browser's. */
      let sealing = false
      let sealFrame = 0

      /**
       * WebKit clamps the scroll while the live row leaves, though the finished reply is as tall. The
       * library takes that for you scrolling up and lets go of the end, and with no change in height
       * nothing brings it back: the conversation drops by a line and stays there.
       */
      const unclamp = (): boolean => {
        const clamped = sealing && state.isAtBottom && content.clientWidth === width && scroller.scrollTop < top - 2 && scroller.scrollHeight - scroller.clientHeight - scroller.scrollTop > 2
        if (!clamped) return false
        // Through the library, which then knows the scroll as its own. What a taller reply adds still glides in.
        state.scrollTop = top
        top = scroller.scrollTop
        remember()
        return true
      }
      // A covered WebKit window suspends animation frames, including a
      // glide already in progress. Settle once at completion and on return,
      // only for a reader who was following the end.
      const catchUp = () => {
        if (!state.isAtBottom || state.scrollDifference <= 1) return
        state.scrollTop = state.targetScrollTop
        top = scroller.scrollTop
        remember()
      }
      const onVisibility = () => {
        if (!document.hidden) catchUp()
      }
      seal.current = () => {
        const live = liveRows(content).some((row) => row.childElementCount > 0)
        const ended = hadLive && !live
        hadLive = live
        if (!ended || !state.isAtBottom) return
        cancelAnimationFrame(sealFrame)
        sealing = !document.hidden
        if (document.hidden) return catchUp()
        unclamp()
        // A folded tool summary can make the final column shorter even
        // though its last paragraph is still below the viewport. Shrinking
        // doesn't start a new glide. Recheck after WebKit delivers the clamp.
        sealFrame = requestAnimationFrame(() => {
          sealFrame = requestAnimationFrame(() => {
            sealing = false
            if (!state.isAtBottom || hadLive || state.scrollDifference <= 1) return
            void scrollToBottom({ animation: latest.current.reduced ? 'instant' : 'smooth', preserveScrollPosition: true })
          })
        })
      }
      // Ahead of the library's own listener.
      const onClamp = (event: Event) => {
        if (event.target === scroller && unclamp()) event.stopImmediatePropagation()
      }

      const remember = () => {
        row = firstVisible(content, visibleTop(scroller))
        place.current.toEnd = scroller.scrollHeight - scroller.scrollTop
        placedAt = null
      }
      const onScroll = () => {
        // The column just changed width: the browser moved the scroll, and `before` puts it back.
        if (content.clientWidth !== width) return
        // The library misses you scrolling up as the column grows: it drops a scroll that comes with a
        // resize, and doesn't know this scroller by its two `overflow` values. Shorter rows also move
        // the scroll up, but leave it at the end.
        const wentUp = scroller.scrollTop < top - 2 && scroller.scrollHeight - scroller.clientHeight - scroller.scrollTop > 2
        top = scroller.scrollTop
        if (wentUp && top !== placedAt && state.isAtBottom) stopScroll()
        if (scroller.scrollTop !== placedAt) remember()
      }

      // The wheel is heard before the scroll it makes: the glide lets go at once, instead of writing its
      // own place over yours until your scroll shows. The library's listener misses this scroller too.
      const onWheel = (event: WheelEvent) => {
        if (event.deltaY >= 0 || event.ctrlKey || !state.isAtBottom || scroller.scrollTop <= 0) return
        if (!scrollsInside(event.target, scroller)) stopScroll()
      }

      // Observers are called in the order they're made: one before the library's and one after.
      const before = new ResizeObserver(() => {
        reading = !state.isAtBottom
        rewrapped = content.clientWidth !== width
        width = content.clientWidth
        glides.current = !latest.current.reduced && !rewrapped && performance.now() - openedAt.current > openingTime && liveRows(content).some((row) => row.childElementCount > 0)
        if (!reading || !rewrapped || !row?.row.isConnected) return
        const box = row.row.getBoundingClientRect()
        scroller.scrollTop += box.top - visibleTop(scroller) - offsetAt(row, box.height)
        placedAt = top = scroller.scrollTop
        place.current.toEnd = scroller.scrollHeight - scroller.scrollTop
      })
      const after = new ResizeObserver(() => {
        const height = liveRows(content).reduce((sum, row) => sum + row.offsetHeight, 0)
        const grew = height > liveHeight
        liveHeight = height
        if (!reading) return
        // The library follows again when rows shrink near the end, though you didn't go there.
        if (state.isAtBottom && state.scrollDifference > 1) stopScroll()
        if (rewrapped) return
        remember()
        if (grew) latest.current.onGrowthBelow()
      })

      document.addEventListener('visibilitychange', onVisibility)
      before.observe(content)
      contentRef(content)
      after.observe(content)
      scroller.addEventListener('scroll', onClamp, { capture: true, passive: true })
      scroller.addEventListener('scroll', onScroll, { passive: true })
      scroller.addEventListener('wheel', onWheel, { passive: true })
      return () => {
        cancelAnimationFrame(sealFrame)
        document.removeEventListener('visibilitychange', onVisibility)
        before.disconnect()
        after.disconnect()
        seal.current = () => {}
        scroller.removeEventListener('scroll', onClamp, { capture: true })
        scroller.removeEventListener('scroll', onScroll)
        scroller.removeEventListener('wheel', onWheel)
        contentRef(null)
      }
    },
    [contentRef, state, stopScroll, scrollToBottom, glides]
  )
  return { place, contentRef: attach }
}
