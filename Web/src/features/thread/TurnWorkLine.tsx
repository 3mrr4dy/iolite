/**
 * A finished turn's work in a session, in one quiet line just before its answer: "Worked for 2m 14s". It opens onto
 * what happened, in order. Simple tells each step in words (StoryList.tsx);
 * Advanced lists what each was given and gave back (turnWork.ts).
 */
import { ChevronRight } from 'lucide-react'
import { useContext, useId, useRef, useState } from 'react'
import type { TranscriptItem } from '@/model/chat/transcriptItem'
import { cn } from '@/lib/utils'
import { prefersStillness } from '@/lib/motion'
import { OpenedRunsContext } from '@/features/thread/StepLines'
import { HoldPlaceContext } from '@/features/thread/transcriptContext'
import { panelRow, runNames, type TurnWork, workEntries, workLine } from '@/features/thread/turnWork'
import { useWorkPanel, workPanelId } from '@/features/thread/workPanelModel'
import { Entry } from '@/features/thread/WorkEntries'
import { WorkFold, workCard, workRows } from '@/features/thread/WorkFold'
import '@/features/thread/turnWork.css'

export interface TurnWorkLineProps {
  work: TurnWork
  items: readonly TranscriptItem[]
  /** The Advanced view. */
  showsTools: boolean
  /** Names the turn in `OpenedRunsContext`, so it stays as you left it while its row is away. */
  name: string
  /** The turn ended just now, with what it said on the way on screen: those words fold from there. */
  folds?: boolean
  /** The message in it a jump went to: it opens for each. */
  reveals?: { id: number } | null
  faded?: boolean
}

export function TurnWorkLine({ work, items, showsTools, name, folds = false, reveals = null, faded = false }: TurnWorkLineProps) {
  const runs = useContext(OpenedRunsContext)
  const holdPlace = useContext(HoldPlaceContext)
  const id = useId()
  /** Steps you opened while the turn ran keep it open. */
  const names = [name, ...runNames(work, items)]
  const panel = useWorkPanel(showsTools ? null : panelRow(work, items))
  const [inline, setOpen] = useState(() => names.some((one) => runs?.has(one)))
  const open = panel ? panel.open : inline
  const [pressed, setPressed] = useState(inline)
  const change = (next: boolean) => {
    for (const one of names) runs?.delete(one)
    if (next) runs?.add(name)
    setOpen(next)
    setPressed(true)
  }
  const revealed = useRef<{ id: number } | null>(null)
  if (!panel && reveals && revealed.current !== reveals) {
    revealed.current = reveals
    if (!open) setOpen(true)
    if (!pressed) setPressed(true)
  }
  const [startsOpen] = useState(() => folds && !prefersStillness())
  const { title, note, spoken } = workLine(work, items)
  const entries = workEntries(work, items, showsTools)
  const label = (
    <>
      <bdi className="turn-work-title">{title}</bdi>
      {note && <span className="shrink-0 tabular-nums">· {note}</span>}
    </>
  )
  return (
    <div data-turn-work="" data-open={open} className={cn('turn-work flex w-full min-w-0 flex-col text-[13px] text-secondary-ink transition-opacity duration-150', faded && 'opacity-40')}>
      {entries.length === 0 ? (
        <p aria-label={spoken} className="turn-work-head py-1">{label}</p>
      ) : (
        <button
          type="button"
          aria-expanded={open}
          aria-controls={open ? (panel ? workPanelId : id) : undefined}
          aria-label={spoken}
          onMouseDown={(event) => { if (panel) event.preventDefault() }}
          onClick={() => {
            if (panel) return panel.toggle()
            if (!open) holdPlace(true)
            change(!open)
          }}
          className="turn-work-head relative -ms-1.5 w-fit max-w-[calc(100%+0.375rem)] cursor-pointer rounded-lg px-1.5 py-1 text-start outline-none hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 pointer-coarse:before:absolute pointer-coarse:before:-inset-y-2 pointer-coarse:before:inset-x-0"
        >
          {label}
          <ChevronRight aria-hidden="true" className="turn-work-chevron size-3 shrink-0 opacity-70" />
        </button>
      )}
      {!panel && entries.length > 0 && (
        <WorkFold id={id} open={open} starts={startsOpen} onClosed={() => holdPlace(false)} label="Work before the answer" className={cn(showsTools ? workRows : workCard, 'gap-3')}>
          {/* Folding by itself, it has only what was on screen: the tools show when you open it. */}
          {entries.filter(({ kind }) => pressed || kind === 'words').map((entry) => (
            <Entry key={`${entry.kind}-${entry.id}`} entry={entry} showsTools={showsTools} found={reveals !== null && reveals.id === entry.id} />
          ))}
        </WorkFold>
      )}
    </div>
  )
}
