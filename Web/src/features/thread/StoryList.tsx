/**
 * What a turn's tools did, in the Simple view (workStory.ts), as a few quiet lines: each step in the
 * Bot's own words where it gave any. The one it's on is in ink, with a light beside it that moves
 * down as it does. What a step did exactly and how long it took show when you press it; what stopped
 * one always does.
 */
import { useLayoutEffect, useRef, useState } from 'react'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { type StoryStep, workStory } from '@/features/thread/workStory'
import '@/features/thread/storyList.css'
import '@/features/thread/workFold.css'

/** A long list shows its newest steps; the earlier ones are a click away. */
const mostRows = 8
const newestRows = 6

export function StoryList({ steps }: { steps: readonly ToolStep[] }) {
  const [showsEarlier, setShowsEarlier] = useState(false)
  const [pressed, setPressed] = useState<string | null>(null)
  const story = workStory(steps)
  const [first] = useState(() => new Set(story.map(({ id }) => id)))
  const earlier = story.length > mostRows ? story.length - newestRows : 0
  const list = useRef<HTMLDivElement>(null)
  const light = useRef<HTMLSpanElement>(null)
  // After every update: a step that opens moves the ones under it.
  useLayoutEffect(() => {
    const row = list.current?.querySelector<HTMLElement>('[data-state="running"]')
    if (!light.current) return
    light.current.toggleAttribute('data-on', Boolean(row))
    if (row) light.current.style.translate = `0 ${row.offsetTop}px`
  })
  return (
    <div ref={list} dir="ltr" className="story-list">
      <span ref={light} aria-hidden="true" className="story-light" />
      {earlier > 0 && (
        <button type="button" aria-expanded={showsEarlier} onClick={() => setShowsEarlier(!showsEarlier)} className="story-earlier">
          {showsEarlier ? 'Show fewer' : `${earlier} earlier`}
        </button>
      )}
      <ol aria-label="What it did">
        {(showsEarlier ? story : story.slice(earlier)).map((step) => (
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

function Row({ step, open, onPress }: { step: StoryStep; open: boolean; onPress: () => void }) {
  const { why, title, problem, state, count, seconds, progress } = step
  const says = why ?? title
  const took = seconds !== null && seconds >= 1 ? Math.round(seconds) : null
  const running = state === 'running'
  // With the Bot's own words above, this says what it did for them.
  const did = [why ? title : null, progress].filter(Boolean).join(' · ')
  return (
    <button type="button" aria-expanded={open} onClick={onPress} data-state={state} className="story-row">
      {running ? <span role="img" aria-label="Doing now" /> : state === 'failed' ? <span role="img" aria-label="Didn’t work" /> : step.sure && <span role="img" aria-label="Done" />}
      <span dir={textDirection(says)} className={cn('story-says', !open && !running && 'line-clamp-2')}>
        {says}
        {count > 1 && <span aria-label={`${count} times`} role="img" className="story-times"> ×{count}</span>}
      </span>
      {problem && <span className="story-under story-problem">{problem}</span>}
      {open && (did || took !== null) && (
        <span className="story-under story-did">
          {did}
          {!running && took !== null && <span role="img" aria-label={spokenSeconds(took)}>{did && ' · '}{shownSeconds(took)}</span>}
        </span>
      )}
    </button>
  )
}
