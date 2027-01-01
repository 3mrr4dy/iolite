/**
 * What a turn did, once it's opened: under the waiting line while it runs (WorkingLine.tsx), then in a
 * session's line (TurnWorkLine.tsx) or under a Bot's reply (ReplyTools.tsx). Simple tells it in words
 * (StoryList.tsx); Advanced lists every step with what it was given and gave back.
 */
import { Brain } from 'lucide-react'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import { FindMarkBar } from '@/features/thread/ChatFindBars'
import { ProgressLines } from '@/features/thread/FoldedLines'
import { MessageMarkdown } from '@/features/thread/MessageText'
import { StepList } from '@/features/thread/StepLines'
import { StoryList } from '@/features/thread/StoryList'
import type { WorkEntry } from '@/features/thread/turnWork'
import '@/features/thread/activity.css'

export function Entry({ entry, showsTools, found = false }: { entry: WorkEntry; showsTools: boolean; found?: boolean }) {
  switch (entry.kind) {
    case 'words':
      return (
        <div data-work-item={entry.id} data-found-bubble={found || undefined} className="relative min-w-0 rounded-md">
          <FindMarkBar item={entry.id} />
          <MessageMarkdown text={entry.text} className="turn-work-words" />
        </div>
      )
    case 'thought':
      return (
        <p className="flex items-center gap-2">
          <Brain aria-hidden="true" className="mx-0.5 size-3.5 shrink-0" />
          <span aria-label={`Thought for ${spokenSeconds(entry.seconds)}`} className="tabular-nums">Thought for {shownSeconds(entry.seconds)}</span>
        </p>
      )
    case 'progress':
      return <ProgressLines todos={entry.todos} helpers={entry.helpers} />
    case 'tools':
      return showsTools ? <StepList steps={entry.steps} /> : <div className="story-inline"><StoryList steps={entry.steps} /></div>
  }
}
