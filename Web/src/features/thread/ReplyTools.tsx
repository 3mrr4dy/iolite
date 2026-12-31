/**
 * The tools behind a Bot's reply: one small line under it, "8 steps". Pressing it opens what the
 * waiting bubble had (StoryList.tsx), beside the conversation, or in place without room there.
 */
import { ChevronRight } from 'lucide-react'
import { useId } from 'react'
import type { ReplyToolsUsed } from '@/features/thread/replyToolsModel'
import { useOpened } from '@/features/thread/StepLines'
import { StoryList } from '@/features/thread/StoryList'
import { Entry } from '@/features/thread/WorkEntries'
import { useWorkPanel, workPanelId } from '@/features/thread/workPanelModel'
import { WorkFold, workCard, workRows } from '@/features/thread/WorkFold'
import '@/features/thread/replyTools.css'

export interface ReplyToolsOpening {
  id: string
  open: boolean
  /** Its list opens beside the conversation, not under the reply. */
  beside: boolean
  toggle: () => void
}

const noNames: readonly string[] = []

/** Whether a reply's tools are open: the mark and the list stand apart in its row. */
export function useReplyTools(used: ReplyToolsUsed | null): ReplyToolsOpening {
  const id = useId()
  const [open, setOpen] = useOpened(used?.names ?? noNames)
  const panel = useWorkPanel(used && !used.entries ? used.names : noNames)
  return panel ? { id: workPanelId, beside: true, ...panel } : { id, open, beside: false, toggle: () => setOpen(!open) }
}

export function ReplyToolsMark({ used, opening }: { used: ReplyToolsUsed; opening: ReplyToolsOpening }) {
  const { failed, title } = used
  return (
    <button
      type="button"
      dir="ltr"
      aria-label={failed ? `${title}, something didn’t work` : title}
      aria-expanded={opening.open}
      aria-controls={opening.open ? opening.id : undefined}
      // As in the waiting line: the message box keeps its focus and its height.
      onMouseDown={(event) => event.preventDefault()}
      onClick={opening.toggle}
      data-reply-tools=""
      className="reply-tools relative flex h-6 w-fit max-w-full min-w-0 cursor-pointer items-center gap-1.5 rounded-full px-1.5 text-[12px] text-secondary-ink outline-none hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-expanded:text-ink pointer-coarse:before:absolute pointer-coarse:before:inset-x-0 pointer-coarse:before:-inset-y-2.5"
    >
      <bdi className="truncate">{title}</bdi>
      {failed && <span aria-hidden="true" className="size-[5px] shrink-0 rounded-full bg-needs-you-ink" />}
      <ChevronRight aria-hidden="true" className="reply-tools-chevron size-3 shrink-0" />
    </button>
  )
}

export function ReplyToolsList({ used, opening }: { used: ReplyToolsUsed; opening: ReplyToolsOpening }) {
  if (opening.beside) return null
  return (
    // The message's own menu opens on a right-click or a long press anywhere else in its row.
    <div dir="ltr" onContextMenu={(event) => event.stopPropagation()} onPointerDown={(event) => event.stopPropagation()} className="w-full min-w-0 text-[13px] text-secondary-ink">
      <WorkFold id={opening.id} open={opening.open} label="Tools used for this reply" className={used.entries ? workRows : workCard}>
        {used.entries ? (
          <div className="flex min-w-0 flex-col gap-3">
            {used.entries.map((entry) => (
              <Entry key={`${entry.kind}-${entry.id}`} entry={entry} showsTools />
            ))}
          </div>
        ) : (
          <div className="story-inline"><StoryList steps={used.steps} /></div>
        )}
      </WorkFold>
    </div>
  )
}

/** Both together, for a turn that ended without a reply for the mark to stand beside. */
export function ReplyTools({ used }: { used: ReplyToolsUsed }) {
  const opening = useReplyTools(used)
  return (
    <div className="flex min-w-0 flex-col">
      <ReplyToolsMark used={used} opening={opening} />
      <ReplyToolsList used={used} opening={opening} />
    </div>
  )
}
