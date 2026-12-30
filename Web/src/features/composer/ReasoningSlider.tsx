/**
 * How hard a model thinks, on one short line: a level name and a slider with a stop
 * for each level the model takes. The name follows the thumb; the level is only sent once it settles.
 */
import { type KeyboardEvent, type PointerEvent, type ReactNode, useEffect, useId, useRef, useState } from 'react'
import { cn } from '@/lib/utils'
import type { ReasoningLevel } from '@/model/chat/chatModel'

/** Steps made with the keys are sent as one, this long after the last. */
const settleDelay = 450

const clamp = (value: number) => Math.min(1, Math.max(0, value))

/** No slider for a fixed level or a provider-managed model. */
export function ReasoningLine({ words }: { words: string }) {
  return (
    <div className="flex h-6 min-w-0 items-center gap-2 text-[12px] leading-4 text-secondary-ink">
      <span className="shrink-0">Effort</span>
      <bdi title={words} className="min-w-0 flex-1 truncate text-end">
        {words}
      </bdi>
    </div>
  )
}

/** `current` is absent on a default nobody reported: the track then has no thumb until one is picked. */
export function ReasoningSlider({ levels, current, recommended, label, unset, pick, action }: {
  /** Weakest first, two or more. */
  levels: readonly ReasoningLevel[]
  current: ReasoningLevel | undefined
  recommended?: ReasoningLevel
  label: (level: ReasoningLevel) => string
  /** What to call having no level set. */
  unset: string
  pick: (level: ReasoningLevel) => void
  action?: ReactNode
}) {
  const id = useId()
  const [hovered, setHovered] = useState<number | null>(null)
  const rail = useRef<HTMLDivElement>(null)
  const drag = useRef<{ pointer: number; from: number; grab: number; hasMoved: boolean } | null>(null)
  const keyed = useRef<{ index: number; timer: ReturnType<typeof setTimeout> } | null>(null)
  /** Where the thumb is until its level is sent. `fraction` only while a pointer holds it. */
  const [preview, setPreview] = useState<{ index: number; fraction?: number } | null>(null)

  const last = levels.length - 1
  const saved = current ? levels.indexOf(current) : -1
  const index = preview?.index ?? saved
  const at = index < 0 ? null : (preview?.fraction ?? index / last)
  const words = index < 0 ? unset : label(levels[index]!)
  const isHeld = preview?.fraction !== undefined

  // Closing the panel, or changing the model, drops a level that hadn't settled.
  useEffect(() => () => clearTimeout(keyed.current?.timer), [])

  const forgetKeys = () => {
    clearTimeout(keyed.current?.timer)
    keyed.current = null
  }
  const cancel = () => {
    forgetKeys()
    drag.current = null
    setPreview(null)
  }
  const commit = (next: number) => {
    cancel()
    if (next !== saved) pick(levels[next]!)
  }
  const flushKeys = () => {
    if (keyed.current) commit(keyed.current.index)
  }

  const isRtl = (element: Element) => getComputedStyle(element).direction === 'rtl'
  /** How far along the track a pointer is, from the weakest level. */
  const along = (x: number) => {
    const track = rail.current
    if (!track) return 0
    const box = track.getBoundingClientRect()
    if (box.width === 0) return 0
    return (isRtl(track) ? box.right - x : x - box.left) / box.width
  }

  const onPointerDown = (event: PointerEvent<HTMLDivElement>) => {
    if (event.button !== 0 || !event.isPrimary || drag.current) return
    const width = rail.current?.getBoundingClientRect().width ?? 0
    const pointer = along(event.clientX)
    // Taken by the thumb, it stays under the same spot of it; anywhere else, it comes to the pointer.
    const isOnThumb = at !== null && Math.abs(pointer - at) * width <= (event.pointerType === 'touch' ? 18 : 9)
    const grab = isOnThumb ? pointer - at : 0
    const fraction = clamp(pointer - grab)
    forgetKeys()
    setHovered(null)
    event.currentTarget.setPointerCapture(event.pointerId)
    drag.current = { pointer: event.pointerId, from: event.clientX, grab, hasMoved: false }
    setPreview({ index: Math.round(fraction * last), fraction })
  }
  const onPointerMove = (event: PointerEvent<HTMLDivElement>) => {
    const held = drag.current
    if (!held && event.pointerType === 'mouse') {
      const stop = Math.round(clamp(along(event.clientX)) * last)
      setHovered(stop)
      return
    }
    if (held?.pointer !== event.pointerId) return
    // A click's own tremble isn't a drag.
    if (!held.hasMoved && Math.abs(event.clientX - held.from) < 3) return
    held.hasMoved = true
    const fraction = clamp(along(event.clientX) - held.grab)
    setPreview({ index: Math.round(fraction * last), fraction })
  }
  const onPointerUp = (event: PointerEvent<HTMLDivElement>) => {
    const held = drag.current
    if (held?.pointer !== event.pointerId) return
    const x = held.hasMoved ? event.clientX : held.from
    commit(Math.round(clamp(along(x) - held.grab) * last))
  }
  const onPointerLost = (event: PointerEvent<HTMLDivElement>) => {
    if (drag.current?.pointer === event.pointerId) cancel()
  }

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    setHovered(null)
    if (event.key === 'Escape') return cancel()
    if (event.altKey || event.ctrlKey || event.metaKey || drag.current) return
    if (event.key === 'Enter') return flushKeys()
    const from = keyed.current?.index ?? saved
    const forward = isRtl(event.currentTarget) ? 'ArrowLeft' : 'ArrowRight'
    const back = isRtl(event.currentTarget) ? 'ArrowRight' : 'ArrowLeft'
    let next: number
    if (event.key === forward || event.key === 'ArrowUp') next = Math.min(last, from + 1)
    else if (event.key === back || event.key === 'ArrowDown') next = Math.max(0, from - 1)
    else if (event.key === 'Home') next = 0
    else if (event.key === 'End') next = last
    else return
    event.preventDefault()
    forgetKeys()
    keyed.current = { index: next, timer: setTimeout(() => commit(next), settleDelay) }
    setPreview({ index: next })
  }

  // The first stop already has enough fill for a grip. A fill never stands
  // for a level the provider hasn't actually reported.
  const peek = !preview && hovered !== null && hovered !== index ? hovered : null
  const displayed = peek === null ? words : label(levels[peek]!)
  return (
    <div className="flex w-full min-w-0 flex-col">
      <div className="grid h-6 pointer-coarse:h-10 grid-cols-[1fr_minmax(0,auto)_1fr] items-center text-[12px] leading-4">
        <span id={id} className="text-secondary-ink">Effort</span>
        <bdi
          title={displayed}
          key={displayed}
          className={cn('max-w-40 truncate text-center text-[13px] font-medium motion-safe:animate-in motion-safe:fade-in-40 motion-safe:duration-100 pointer-coarse:text-[15px]', peek === null ? 'text-ink' : 'text-secondary-ink')}
        >
          {displayed}
        </bdi>
        <span className="flex justify-end">{action}</span>
      </div>
      <div
        role="slider"
        tabIndex={0}
        aria-labelledby={id}
        aria-orientation="horizontal"
        aria-description={recommended && levels.includes(recommended) ? `Default: ${label(recommended)}` : undefined}
        aria-valuemin={index < 0 ? 0 : 1}
        aria-valuemax={levels.length}
        aria-valuenow={index + 1}
        aria-valuetext={words}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerLeave={() => setHovered(null)}
        onPointerUp={onPointerUp}
        onPointerCancel={onPointerLost}
        onLostPointerCapture={onPointerLost}
        onKeyDown={onKeyDown}
        onBlur={flushKeys}
        className="group/effort flex h-8 touch-pan-y cursor-pointer items-center rounded-full px-(--inset) outline-none select-none [--inset:14px] pointer-coarse:h-12 pointer-coarse:[--inset:21px]"
      >
        <div ref={rail} className="relative h-6 w-full pointer-coarse:h-[38px]">
          <div className="absolute inset-y-0 -inset-x-(--inset) overflow-hidden rounded-full bg-ink/8 ring-1 ring-ink/4 ring-inset group-focus-visible/effort:ring-2 group-focus-visible/effort:ring-ring group-focus-visible/effort:ring-offset-2 group-focus-visible/effort:ring-offset-floating forced-colors:border">
            {at !== null && (
              <div
                className={cn('absolute inset-y-0 start-0 rounded-full bg-ink forced-colors:bg-[Highlight]', !isHeld && 'motion-safe:transition-[width] motion-safe:duration-200 motion-safe:ease-out')}
                style={{ width: `calc(${at * 100}% + ${2 * (1 - at)} * var(--inset))` }}
              />
            )}
          </div>
          {levels.map((level, stop) => {
            const fraction = stop / last
            const filled = at !== null && fraction <= at
            return (
              <span
                key={level}
                aria-hidden="true"
                className={cn(
                  'pointer-events-none absolute top-1/2 grid size-5 -translate-y-1/2 place-items-center rounded-full motion-safe:transition-colors motion-safe:duration-150',
                  filled ? 'text-floating' : 'text-ink',
                  peek === stop && 'bg-current/10'
                )}
                style={{ insetInlineStart: `calc(${fraction * 100}% - 10px)` }}
              >
                <span className={cn(
                  'rounded-full motion-safe:transition-[opacity,scale] motion-safe:duration-150',
                  recommended === level ? 'size-[7px] border-[1.25px] border-current opacity-85' : 'size-1 bg-current opacity-40 pointer-coarse:size-[5px]',
                  at !== null && Math.abs(at - fraction) < 0.01 && 'opacity-0',
                  peek === stop && 'scale-125 opacity-100'
                )} />
              </span>
            )
          })}
          {at !== null && (
            <span
              aria-hidden="true"
              style={{ insetInlineStart: `calc(${at * 100}% - 10px)` }}
              className={cn(
                'pointer-events-none absolute top-1/2 grid size-5 -translate-y-1/2 place-items-center rounded-full bg-floating/10 ring-1 ring-floating/15 ring-inset',
                isHeld ? 'scale-110' : 'motion-safe:transition-[inset-inline-start,scale] motion-safe:duration-200 motion-safe:ease-out'
              )}
            >
              <span className="h-3 w-[2px] rounded-full bg-floating pointer-coarse:h-[18px] forced-colors:bg-[HighlightText]" />
            </span>
          )}
        </div>
      </div>
    </div>
  )
}
