/** What a Bot's reply says about the tools behind it, in a line under it (ReplyTools.tsx). */
import { createContext } from 'react'
import type { ToolStep, TranscriptItem } from '@/model/chat/transcriptItem'
import { panelRow, runNames, stepsOf, type TurnWork, type WorkEntry, workEntries } from '@/features/thread/turnWork'
import { usedTools } from '@/features/thread/usedTools'
import { storySummary } from '@/features/thread/workStory'

export interface ReplyToolsUsed {
  steps: readonly ToolStep[]
  /** Some call didn't work. */
  failed: boolean
  /** Its turn in `OpenedRunsContext`: each run of steps in it by its first, as the waiting bubble names them, so a list you left open stays open. */
  names: readonly string[]
  panelRow: number
  title: string
  /** Every step, in order, for the Advanced view; `null` in the Simple one, which has `steps`. */
  entries: readonly WorkEntry[] | null
}

/** For the reply in the row under it; `null` when it used none. */
export const ReplyToolsContext = createContext<ReplyToolsUsed | null>(null)

export function replyTools(work: TurnWork, items: readonly TranscriptItem[], showsTools: boolean): ReplyToolsUsed {
  const steps = stepsOf(work, items)
  const entries = showsTools ? workEntries(work, items, true) : null
  const summary = usedTools(steps).length > 0 ? storySummary(steps) : { title: 'Steps before this reply', failed: false }
  const names = [...runNames(work, items), `work-${work.id}`]
  return { steps, names, panelRow: panelRow(work, items), ...summary, entries }
}
