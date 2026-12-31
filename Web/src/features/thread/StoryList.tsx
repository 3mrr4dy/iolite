/**
 * What a turn's tools did, in the Simple view (workStory.ts), as a few quiet lines: each step in the
 * Bot's own words where it gave any, after a small mark, with how long it took at the end. The one
 * it's on is in ink, with a light on its mark that moves down as it does. What stopped a step always
 * shows. Only a step with more to say can be pressed.
 */
import { ChevronDown } from 'lucide-react'
import { useLayoutEffect, useRef, useState } from 'react'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { type StoryStep, workStory } from '@/features/thread/workStory'
import '@/features/thread/storyList.css'
import '@/features/thread/workFold.css'

/** A long list opens at its newest steps; the earlier ones are a click away. */
const mostRows = 8
const newestRows = 6
const earlierOf = (count: number) => (count > mostRows ? count - newestRows : 0)

/** `asked`: what the turn answers, whose direction the list has until a step gives a reason. */
export function StoryList({ steps, asked = null }: { steps: readonly ToolStep[]; asked?: string | null }) {
  const [pressed, setPressed] = useState<string | null>(null)
  const story = workStory(steps)
  const [first] = useState(() => new Set(story.map(({ id }) => id)))
  // Settled as it opens: a step that comes later never takes one you're reading away.
  const [folds] = useState(() => earlierOf(story.length) > 0)
  const [hidden, setHidden] = useState(() => earlierOf(story.length))
  const list = useRef<HTMLDivElement>(null)
  const light = useRef<HTMLSpanElement>(null)
  // After every update: a step that opens moves the ones under it.
  useLayoutEffect(() => {
    const row = list.current?.querySelector<HTMLElement>('[data-state="running"]')
    if (!light.current) return
    light.current.toggleAttribute('data-on', Boolean(row))
    if (row) light.current.style.translate = `0 ${row.offsetTop}px`
  })
  // One side for the whole list, so its marks and times stay in line in either language.
  const reads = textDirection(story.find(({ why }) => why)?.why ?? asked ?? '')
  const failedBefore = story.slice(0, hidden).some(({ state }) => state === 'failed')
  return (
    <div ref={list} dir={reads === 'rtl' ? 'rtl' : 'ltr'} className="story-list">
      <span ref={light} aria-hidden="true" className="story-light" />
      {folds && (
        <button type="button" aria-expanded={hidden === 0} onClick={() => setHidden(hidden > 0 ? 0 : earlierOf(story.length))} className="story-row story-earlier">
          <span dir="ltr" className="story-says">{hidden > 0 ? `${hidden} earlier steps` : 'Show fewer'}</span>
          {failedBefore && <span role="img" aria-label="Something didn’t work" className="story-mark" data-failed="" />}
          <ChevronDown aria-hidden="true" className="story-chevron" />
        </button>
      )}
      <ol aria-label="What it did">
        {story.slice(hidden).map((step) => (
          <li key={step.id} data-fresh={!first.has(step.id) || undefined} className="work-item">
            <div className="min-h-0 min-w-0 overflow-hidden">
              <Row step={step} open={pressed === step.id} onPress={() => setPressed(pressed === step.id ? null : step.id)} />
            </div>
          </li>
        ))}
      </ol>
    </div>
  )
}

const marks = { running: 'Doing now', failed: 'Didn’t work', done: 'Done' }

function Row({ step, open, onPress }: { step: StoryStep; open: boolean; onPress: () => void }) {
  const { why, title, problem, state, count, seconds, progress } = step
  const words = useRef<HTMLSpanElement>(null)
  const [cut, setCut] = useState(false)
  const running = state === 'running'
  const took = !running && seconds !== null && seconds >= 1 ? Math.round(seconds) : null
  // The Bot's reason for a step that failed doesn't say that it did.
  const stopped = state === 'failed' ? problem ?? (why ? title : null) : null
  // With the Bot's own words above, this says what it did for them.
  const did = why && stopped !== title ? title : null
  const more = did !== null || cut
  const clamped = !open && !running
  useLayoutEffect(() => {
    const line = words.current
    // Open, nothing is cut off, and it still has to close.
    if (!line || !clamped) return
    const measure = () => setCut(line.scrollHeight > line.clientHeight + 1)
    measure()
    if (typeof ResizeObserver === 'undefined') return
    const watch = new ResizeObserver(measure)
    watch.observe(line)
    return () => watch.disconnect()
  }, [clamped, more, why, title, count])
  const label = state === 'done' && !step.sure ? null : marks[state]
  const inside = (
    <>
      <span role={label ? 'img' : undefined} aria-label={label ?? undefined} aria-hidden={label ? undefined : true} className="story-mark" />
      {/* A title is the app's own English, even around an Arabic file name. */}
      <span ref={words} dir={why ? textDirection(why) : 'ltr'} className={cn('story-says', clamped && 'line-clamp-2')}>
        {why ?? title}
        {count > 1 && <span dir="ltr" aria-label={`${count} times`} role="img" className="story-times"> ×{count}</span>}
      </span>
      {running && progress && <span dir="ltr" className="story-time">{progress}</span>}
      {took !== null && <span dir="ltr" role="img" aria-label={spokenSeconds(took)} className="story-time">{shownSeconds(took)}</span>}
      {stopped && <span dir="ltr" className="story-under story-problem">{stopped}</span>}
      {open && did && <span dir="ltr" className="story-under">{did}</span>}
    </>
  )
  if (!more) return <div data-state={state} className="story-row">{inside}</div>
  return (
    <button type="button" aria-expanded={open} onClick={onPress} data-state={state} className="story-row">
      {inside}
      <ChevronDown aria-hidden="true" className="story-chevron" />
    </button>
  )
}
