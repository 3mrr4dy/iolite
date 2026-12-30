/**
 * What a turn did, once it's opened: under the waiting line while it runs (WorkingLine.tsx), then in a
 * session's line (TurnWorkLine.tsx) or under a Bot's reply (ReplyTools.tsx). Simple names the tools and how often each was used, never what they were given
 * or gave back; Advanced lists every step.
 */
import { Brain, CircleAlert, Plug } from 'lucide-react'
import { lazy, type ReactNode, Suspense, useState } from 'react'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import { cn } from '@/lib/utils'
import { duration } from '@/features/thread/activitySummary'
import { FindMarkBar } from '@/features/thread/ChatFindBars'
import { ProgressLines } from '@/features/thread/FoldedLines'
import { nowDoing } from '@/features/thread/liveActivity'
import { macAction } from '@/features/thread/macActivity'
import { MessageMarkdown } from '@/features/thread/MessageText'
import { StepList } from '@/features/thread/StepLines'
import { toolIcon } from '@/features/thread/toolIcons'
import type { WorkEntry } from '@/features/thread/turnWork'
import { actionNote, callsNote, type ServiceAction, type UsedTool, usedTools } from '@/features/thread/usedTools'
import '@/features/thread/activity.css'
import '@/features/thread/workFold.css'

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
      return showsTools ? <StepList steps={entry.steps} /> : <UsedTools tools={usedTools(entry.steps)} />
  }
}

function PlugMark(_: { name: string }) {
  return <Plug aria-hidden="true" className="size-3.5" />
}

/** The services' marks are many drawings, so they load as the first work with one opens. Without them, a plug does. */
const ServiceMark = lazy(() =>
  import('@/features/apps/ServiceIcon').then(
    ({ ServiceIcon }) => ({ default: ({ name }: { name: string }) => <ServiceIcon service={name} icon={Plug} size={18} /> }),
    () => ({ default: PlugMark })
  )
)

/** Which of a list's rows came in while it was open: those make their own room (workFold.css). */
function useFresh(names: readonly string[]): (name: string) => boolean {
  const [first] = useState(() => new Set(names))
  return (name) => !first.has(name)
}

function Row({ fresh, className, children }: { fresh: boolean; className: string; children: ReactNode }) {
  return (
    <li data-fresh={fresh || undefined} className="work-item min-w-0">
      <div className="min-h-0 min-w-0 overflow-hidden">
        <div className={className}>{children}</div>
      </div>
    </li>
  )
}

export function UsedTools({ tools }: { tools: readonly UsedTool[] }) {
  const fresh = useFresh(tools.map(({ id }) => id))
  return (
    <ul aria-label="Tools used" className="flex min-w-0 flex-col text-[13px] leading-[18px]">
      {tools.map((tool) => (
        <Row key={tool.id} fresh={fresh(tool.id)} className="flex min-w-0 items-start gap-2 py-1">
          <Tool tool={tool} />
        </Row>
      ))}
    </ul>
  )
}

function Tool({ tool }: { tool: UsedTool }) {
  const Icon = toolIcon(tool.tool)
  const { actions, service, running, progress } = tool
  const fresh = useFresh(actions.map(({ id }) => id))
  const asked = actions.length > 0
  const note = asked ? null : callsNote(tool)
  return (
    <>
      <span className="grid size-[18px] shrink-0 place-items-center text-secondary-ink">
        {service ? (
          <Suspense fallback={<PlugMark name={service} />}>
            <ServiceMark name={service} />
          </Suspense>
        ) : (
          <Icon aria-hidden="true" className="size-3.5" />
        )}
      </span>
      <div className="min-w-0 flex-1">
        {/* What a service, the browser or the Mac was asked to do says how each went. */}
        <Counted label={asked && service ? service : running ? nowDoing(running) : tool.label} note={[progress, note].filter(Boolean).join(' · ') || null} calls={asked ? null : tool} />
        {asked && (
          <ul aria-label={`What ${service ?? (macAction(tool.tool) ? 'your Mac' : 'the browser')} was asked to do`} className="flex min-w-0 flex-col text-[12.5px]">
            {actions.map((action) => (
              <Row key={action.id} fresh={fresh(action.id)} className="pt-0.5">
                <Counted quiet label={action.label} note={actionNote(action)} calls={action} />
              </Row>
            ))}
          </ul>
        )}
      </div>
    </>
  )
}

/** A name, then how often, which wrap together. At the end, how long it took and whether it's at work or didn't work. `calls`: none for a name whose own rows say so. */
function Counted({ label, note, calls, quiet = false }: { label: string; note: string | null; calls: Pick<ServiceAction, 'count' | 'failed' | 'active' | 'seconds'> | null; quiet?: boolean }) {
  const time = calls && calls.seconds !== null && calls.seconds >= 1 ? calls.seconds : null
  return (
    <span className="flex min-w-0 items-start gap-2.5">
      <span className="min-w-0 flex-1 [overflow-wrap:anywhere] text-secondary-ink">
        <bdi className={quiet ? undefined : 'text-ink'}>{label}</bdi>
        {note && <span className={cn('tabular-nums', calls && calls.failed > 0 && 'text-danger')}> · {note}</span>}
      </span>
      {time !== null && <span role="img" aria-label={spokenSeconds(Math.round(time))} className="shrink-0 text-[12px] text-secondary-ink tabular-nums">{duration(time)}</span>}
      {calls && calls.active > 0 ? (
        <span role="img" aria-label="Running" className="grid h-[18px] w-3 shrink-0 place-items-center"><span className="work-now size-1.5 rounded-full" /></span>
      ) : calls && calls.failed === calls.count ? (
        // Its words say so.
        <CircleAlert aria-hidden="true" className="mt-[3px] size-3 shrink-0 text-danger" />
      ) : null}
    </span>
  )
}
