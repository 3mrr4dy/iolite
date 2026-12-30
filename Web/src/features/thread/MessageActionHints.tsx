/** One floating hint per visible transcript. A long chat has hundreds of action
 * buttons, but the pointer or keyboard can only ask about one at a time. */
import { type RefObject, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'

export function MessageActionHints({ log }: { log: RefObject<HTMLElement | null> }) {
  const [button, setButton] = useState<HTMLButtonElement | null>(null)
  const hint = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const element = log.current
    if (!element) return
    let target: HTMLButtonElement | null = null
    let timer: ReturnType<typeof setTimeout> | undefined
    let warm = 0
    const dismiss = () => {
      clearTimeout(timer)
      if (target) setButton(null)
      target = null
    }
    const action = (node: EventTarget | null) => node instanceof Element ? node.closest<HTMLButtonElement>('button.message-action') : null
    const show = (event: PointerEvent | FocusEvent) => {
      const next = action(event.target)
      if (!next || next === target || next.disabled || next.getAttribute('aria-expanded') === 'true') return
      const focused = event.type === 'focusin'
      if (focused ? !next.matches(':focus-visible') : (event as PointerEvent).pointerType === 'touch') return
      dismiss()
      target = next
      const display = () => {
        if (target !== next || !element.contains(next)) return
        warm = performance.now() + 300
        setButton(next)
      }
      if (focused || performance.now() < warm) display()
      else timer = setTimeout(display, 350)
    }
    const leave = (event: PointerEvent | FocusEvent) => {
      if (target && target !== action(event.relatedTarget)) dismiss()
    }
    const escape = (event: KeyboardEvent) => { if (event.key === 'Escape') dismiss() }
    const controller = new AbortController()
    const options = { signal: controller.signal }
    element.addEventListener('pointerover', show, options)
    element.addEventListener('pointerout', leave, options)
    element.addEventListener('focusin', show, options)
    element.addEventListener('focusout', leave, options)
    element.addEventListener('scroll', dismiss, options)
    window.addEventListener('pointerdown', dismiss, { ...options, capture: true })
    window.addEventListener('keydown', escape, options)
    window.addEventListener('resize', dismiss, options)
    return () => {
      controller.abort()
      clearTimeout(timer)
    }
  }, [log])

  useLayoutEffect(() => {
    const tip = hint.current
    if (!button || !tip) return
    const box = button.getBoundingClientRect()
    const left = box.left + (box.width - tip.offsetWidth) / 2
    tip.style.left = Math.max(8, Math.min(window.innerWidth - tip.offsetWidth - 8, left)) + 'px'
    const above = box.bottom + tip.offsetHeight + 16 > window.innerHeight
    tip.style.top = (above ? box.top - tip.offsetHeight - 8 : box.bottom + 8) + 'px'
    // A message can disappear without pointerout (undo, a new page, or filtering).
    const observer = new ResizeObserver(() => {
      if (!button.isConnected || !button.offsetWidth) setButton(null)
    })
    observer.observe(button)
    return () => observer.disconnect()
  }, [button])

  // The control already exposes exactly these words as its accessible name.
  return button && createPortal(
    <div aria-hidden="true" ref={hint} data-state="open" data-slot="tooltip-content" className="ui-surface ui-pop pointer-events-none fixed z-50 w-fit rounded-[10px] bg-popover px-2.5 py-1.5 text-[13px] leading-[18px] text-popover-foreground">
      {button.getAttribute('aria-label')}
    </div>, document.body
  )
}
