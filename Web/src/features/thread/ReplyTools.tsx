/**
 * The tools behind a Bot's reply: a tiny stack of their icons beside it, which opens the list the
 * waiting bubble had, in place under the reply. It says nothing by itself: a chat with a Bot reads as
 * messages, not as a log.
 */
import { ChevronRight, CircleAlert } from 'lucide-react'
import { useId } from 'react'
import { cn } from '@/lib/utils'
import type { ReplyToolsUsed } from '@/features/thread/replyToolsModel'
import { useOpened } from '@/features/thread/StepLines'
import { Entry, UsedTools } from '@/features/thread/WorkEntries'
import { WorkFold, workRows } from '@/features/thread/WorkFold'
import '@/features/thread/replyTools.css'

export interface ReplyToolsOpening {
  id: string
  open: boolean
  toggle: () => void
}

const noNames: readonly string[] = []

/** Whether a reply's tools are open: the mark and the list stand apart in its row. */
export function useReplyTools(used: ReplyToolsUsed | null): ReplyToolsOpening {
  const id = useId()
  const [open, setOpen] = useOpened(used?.names ?? noNames)
  return { id, open, toggle: () => setOpen(!open) }
}

export function ReplyToolsMark({ used, opening, className }: { used: ReplyToolsUsed; opening: ReplyToolsOpening; className?: string }) {
  const { icons, failed, label } = used
  return (
    <button
      type="button"
      aria-label={label}
      aria-expanded={opening.open}
      aria-controls={opening.open ? opening.id : undefined}
      onClick={opening.toggle}
      data-reply-tools=""
      className={cn(
        'reply-tools relative flex h-[18px] w-fit shrink-0 cursor-pointer items-center rounded-full text-secondary-ink outline-none hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-expanded:text-ink pointer-coarse:before:absolute pointer-coarse:before:-inset-x-3 pointer-coarse:before:-inset-y-[13px]',
        className
      )}
    >
      {icons.map((Icon, at) => (
        <span key={at} className="reply-tool grid size-[18px] place-items-center rounded-full bg-selection">
          <Icon aria-hidden="true" className="size-2.5" />
        </span>
      ))}
      {failed && <CircleAlert aria-hidden="true" className="reply-tools-failed ms-1 size-3 text-danger" />}
      <ChevronRight aria-hidden="true" className="reply-tools-chevron ms-0.5 size-3 opacity-70" />
    </button>
  )
}

export function ReplyToolsList({ used, opening }: { used: ReplyToolsUsed; opening: ReplyToolsOpening }) {
  return (
    // The message's own menu opens on a right-click or a long press anywhere else in its row.
    <div dir="ltr" onContextMenu={(event) => event.stopPropagation()} onPointerDown={(event) => event.stopPropagation()} className="w-full min-w-0 text-[13px] text-secondary-ink">
      <WorkFold id={opening.id} open={opening.open} label="Tools used for this reply" className={workRows}>
        {used.entries ? (
          <div className="flex min-w-0 flex-col gap-3">
            {used.entries.map((entry) => (
              <Entry key={`${entry.kind}-${entry.id}`} entry={entry} showsTools />
            ))}
          </div>
        ) : (
          <UsedTools tools={used.tools} />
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
