/** The steps under a running Bot's waiting line in the Simple view: what it did and does, by name (`liveActivity.ts`). */
import { Check, X } from 'lucide-react'
import { type CSSProperties, useState } from 'react'
import { duration } from '@/features/thread/activitySummary'
import { type LiveStep, liveSteps } from '@/features/thread/liveActivity'
import { moreButton } from '@/features/thread/StepLines'
import { toolIcon } from '@/features/thread/toolIcons'
import { spokenSeconds } from '@/model/chat/replyTime'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { cn } from '@/lib/utils'

/** The newest lines shown before you ask for the rest; one more than this isn't worth a button. */
const newest = 6

export function LiveSteps({ steps }: { steps: readonly ToolStep[] }) {
  const [showsEarlier, setShowsEarlier] = useState(false)
  const lines = liveSteps(steps)
  const earlier = lines.length > newest + 1 ? lines.length - newest : 0
  return (
    <>
      {earlier > 0 && (
        <button type="button" aria-expanded={showsEarlier} onClick={() => setShowsEarlier(!showsEarlier)} className={cn(moreButton, 'px-2 py-1')}>
          {showsEarlier ? 'Hide' : 'Show'} {earlier} earlier
        </button>
      )}
      <ul aria-label="Steps so far" className="flex min-w-0 flex-col">
        {(showsEarlier ? lines : lines.slice(earlier)).map((line, at) => (
          <LiveStepRow key={line.id} line={line} at={at} />
        ))}
      </ul>
    </>
  )
}

const stateWords = { running: 'Running', done: 'Done', failed: 'Didn’t work' }

function LiveStepRow({ line, at }: { line: LiveStep; at: number }) {
  const { tool, label, action, state, count, seconds } = line
  const Icon = toolIcon(tool)
  const time = seconds !== null && seconds >= 1 ? seconds : null
  return (
    <li data-state={state} style={{ '--at': at } as CSSProperties} className="live-step flex min-w-0 items-center gap-2.5 rounded-lg px-1.5 py-1 text-[12.5px] leading-[18px]">
      <Icon aria-hidden="true" className="size-3.5 shrink-0 text-secondary-ink" strokeWidth={1.75} />
      <span className={cn('min-w-0 flex-1 [overflow-wrap:anywhere]', state === 'running' ? 'text-ink' : 'text-secondary-ink')}>
        {label}
        {action && <span className="text-secondary-ink"> · {action}</span>}
        {count > 1 && <span aria-label={`, ${count} times`} role="img" className="tabular-nums"> ×{count}</span>}
      </span>
      {time !== null && <span aria-label={spokenSeconds(Math.round(time))} role="img" className="shrink-0 ps-3 text-[11.5px] text-secondary-ink tabular-nums">{duration(time)}</span>}
      <span className="flex size-3.5 shrink-0 items-center justify-center">
        <span key={state} role="img" aria-label={stateWords[state]} data-state={state} className={cn('live-step-mark flex items-center justify-center', state === 'running' ? 'size-1.5 rounded-full' : state === 'failed' ? 'text-danger' : 'text-secondary-ink')}>
          {state === 'done' && <Check aria-hidden="true" className="size-3" strokeWidth={2.25} />}
          {state === 'failed' && <X aria-hidden="true" className="size-3" strokeWidth={2.25} />}
        </span>
      </span>
    </li>
  )
}
