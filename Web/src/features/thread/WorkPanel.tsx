/**
 * A turn as one piece of work, floating at the conversation's trailing side: what you asked, and what
 * the Bot did for it (StoryList.tsx). The same while it works and once it's done. It opens from the
 * turn's line and stays until you close it.
 */
import { X } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { IconButton } from '@/components/IconButton'
import { textDirection } from '@/lib/bidi'
import { prefersStillness } from '@/lib/motion'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { StoryList } from '@/features/thread/StoryList'
import { toldSteps } from '@/features/thread/usedTools'
import { Entry } from '@/features/thread/WorkEntries'
import type { WorkEntry } from '@/features/thread/turnWork'
import { workPanelId } from '@/features/thread/workPanelModel'
import '@/features/thread/workPanel.css'

export interface PanelTurn {
  /** Another turn starts afresh. */
  key: string
  /** What you wrote that began it. */
  asked: string | null
  steps: readonly ToolStep[]
  entries?: readonly WorkEntry[]
  reveals?: { id: number } | null
  running: boolean
  /** Once it's done and was watched. */
  seconds: number | null
}

/** A little more than leaving takes (workPanel.css), ms. */
const leaveTime = 220

export function WorkPanel({ turn, onClose }: { turn: PanelTurn | null; onClose: () => void }) {
  // What it showed last stays on it while it leaves.
  const [last, setLast] = useState(turn)
  if (turn && turn !== last) setLast(turn)
  const gone = turn === null
  useEffect(() => {
    if (!gone) return
    const timer = setTimeout(() => setLast(null), prefersStillness() ? 0 : leaveTime)
    return () => clearTimeout(timer)
  }, [gone])
  const shown = turn ?? last
  return shown && <Panel key={shown.key} turn={shown} leaving={gone} onClose={onClose} />
}

function Panel({ turn: { asked, steps, running, seconds, entries, reveals }, leaving, onClose }: { turn: PanelTurn; leaving: boolean; onClose: () => void }) {
  const list = useRef<HTMLDivElement>(null)
  /** It follows the newest step until you scroll up. */
  const follows = useRef(true)
  const count = toldSteps(steps).length
  useEffect(() => {
    const box = list.current
    if (running && box && follows.current) box.scrollTop = box.scrollHeight
  }, [count, running])
  useEffect(() => {
    if (reveals && !leaving) list.current?.querySelector<HTMLElement>(`[data-work-item="${reveals.id}"]`)?.scrollIntoView?.({ block: 'nearest' })
  }, [reveals, leaving])
  const took = !running && seconds !== null && seconds >= 1 ? seconds : null
  const title = asked ?? (running ? 'Working on it' : 'What it did')
  return (
    <aside
      id={workPanelId}
      dir="ltr"
      aria-label="What it did"
      inert={leaving}
      data-leaving={leaving || undefined}
      onKeyDown={(event) => {
        if (event.key !== 'Escape') return
        event.stopPropagation()
        onClose()
      }}
      className="work-panel"
    >
      <header className="work-panel-head">
        <h2 dir={textDirection(title)} title={title} className="work-panel-asked">{title}</h2>
        {took !== null && <span role="img" aria-label={`Took ${spokenSeconds(took)}`} className="work-panel-time">{shownSeconds(took)}</span>}
        <IconButton label="Close" icon={X} look="plain" size={26} tip={false} onClick={onClose} />
      </header>
      <div
        ref={list}
        className="work-panel-list thin-scroll"
        onScroll={({ currentTarget: box }) => {
          follows.current = box.scrollHeight - box.scrollTop - box.clientHeight < 24
        }}
      >
        {entries ? entries.map(entry => entry.kind === 'tools'
          ? <StoryList key={`steps-${entry.id}`} steps={entry.steps} asked={asked} />
          : <Entry key={`${entry.kind}-${entry.id}`} entry={entry} showsTools={false} found={reveals?.id === entry.id} />
        ) : <StoryList steps={steps} asked={asked} />}
      </div>
    </aside>
  )
}
