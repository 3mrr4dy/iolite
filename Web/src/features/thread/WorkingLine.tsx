/**
 * Port of Bubbles.swift's `WorkingRow` and ReplyTimeLine.swift's `ReplyElapsed`: what a Bot is doing
 * while you wait. One line from the moment you send until its words come: the same face stays in the
 * same place while what's beside it changes, and the steps so far open under it.
 */
import { ChevronRight } from 'lucide-react'
import { createContext, type CSSProperties, useContext, useEffect, useId, useLayoutEffect, useRef, useState } from 'react'
import { AgentAvatar } from '@/components/avatar/AgentAvatar'
import type { Contact } from '@/model/contact'
import { shownSeconds, spokenSeconds } from '@/model/chat/replyTime'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import { useReducedMotion } from '@/features/shell/navigation'
import { leaveCapsule } from '@/features/thread/arrivalMotion'
import { glideCapsule } from '@/features/thread/capsuleGlide'
import { StepList, useOpenedRun } from '@/features/thread/StepLines'
import { UsedTools } from '@/features/thread/WorkEntries'
import { WorkFold, workRows } from '@/features/thread/WorkFold'
import { toldSteps, usedTools } from '@/features/thread/usedTools'
import { thinkingWords, typingWords, stoppingWords, reconnectingWords, type WorkingWords } from '@/features/thread/transcriptRows'
import '@/features/thread/activity.css'

/** The Bot this conversation is with, for its working avatar; `null` in a room. */
export const ChatContactContext = createContext<Contact | null>(null)

/** What shows stays at least this long (ms), so a run of quick tools reads as a few changes, not a flicker. */
const leastShown = 450
/** "Thinking…" between two tools only shows once the Bot has thought this long (ms). */
const leastThinking = 700

/** Whether `next` is `shown` with more of it written, as a line of reasoning is while it comes in. */
function goesOn(shown: WorkingWords, next: WorkingWords): boolean {
  return shown.target === next.target && (next.text.startsWith(shown.text) || shown.text.startsWith(next.text))
}

/** `words`, changing at a pace you can read. Progress and more of the same line show at once. */
export function useSteadyWords(words: WorkingWords): WorkingWords {
  const [kept, setKept] = useState(words)
  const shownAt = useRef(0)
  const latest = useRef(words)
  latest.current = words
  const immediate = [reconnectingWords, stoppingWords].includes(words.text) || [reconnectingWords, stoppingWords].includes(kept.text)
  const waits = !immediate && !goesOn(kept, words)
  useEffect(() => {
    if (!waits) return setKept(latest.current)
    const still = shownAt.current + leastShown - Date.now()
    const timer = setTimeout(
      () => {
        shownAt.current = Date.now()
        setKept(latest.current)
      },
      Math.max(still, words.text === thinkingWords ? leastThinking : 0)
    )
    return () => clearTimeout(timer)
  }, [waits, words.text, words.target])
  return waits ? kept : words
}

/** The words, each new ones coming in as the ones before go. */
function Words({ words, reduced, dots }: { words: WorkingWords; reduced: boolean; dots: boolean }) {
  const shown = useSteadyWords(words)
  // Counts what it's doing, not its progress or a line still being written.
  const [turn, setTurn] = useState({ words: shown, count: 0, before: null as WorkingWords | null })
  if (turn.words !== shown) setTurn(goesOn(turn.words, shown) ? { ...turn, words: shown } : { words: shown, count: turn.count + 1, before: turn.words })
  const { before, count } = turn
  // The words change after a pause of their own, when nothing around them does.
  const line = useRef<HTMLSpanElement>(null)
  useLayoutEffect(() => glideCapsule(line.current, reduced), [count, reduced])
  const waves = dots && (shown.text.endsWith('…') || shown.target !== undefined)
  return (
    <span className="flex min-w-0 items-center">
      <span ref={line} dir="ltr" className="relative flex min-w-0">
        {before && (
          <span key={`${count}-before`} aria-hidden="true" className="activity-words-out absolute inset-0 truncate">
            <Phrase words={before} dots={waves} />
          </span>
        )}
        <span key={count} role="status" aria-label={shown.spoken ?? shown.text} title={shown.text} className={cn('min-w-0 truncate', count > 0 && 'activity-words')}>
          <Phrase words={shown} dots={waves} />
        </span>
      </span>
      {waves && <Dots className="activity-dots" />}
    </span>
  )
}

function Dots({ className }: { className?: string }) {
  return <span aria-hidden="true" className={cn('thinking-dots inline-flex shrink-0 items-center gap-[3px]', className)}><i /><i /><i /></span>
}

/** `dots`: three that move stand in for the words' own "…". */
function Phrase({ words, dots }: { words: WorkingWords; dots: boolean }) {
  return (
    <>
      <bdi dir={textDirection(words.text)} className="activity-label">{dots ? words.text.replace(/…$/, '') : words.text}</bdi>
      {words.target && (
        <bdi dir={textDirection(words.target)} className="activity-target ms-1.5 text-secondary-ink">
          {words.target}
        </bdi>
      )}
      {words.progress && <span className="text-secondary-ink tabular-nums"> · {words.progress}</span>}
    </>
  )
}

/**
 * A session has no face: nine dots stand in for it. A light crosses them corner to corner while the
 * model thinks, and runs along the rows while a tool works.
 */
function SessionMark() {
  return (
    <span aria-hidden="true" className="session-mark">
      {Array.from({ length: 9 }, (_, index) => (
        <span key={index} style={{ '--across': index % 3, '--down': Math.floor(index / 3) } as CSSProperties} />
      ))}
    </span>
  )
}

/** The Bot whose face waits here. A session has none, and a room says who itself. */
const botOf = (contact: Contact | null) => (contact && !contact.id.startsWith('session:') ? contact : null)

/** The same face waits and then types. A tool or network delay has its own explanation. */
export function WorkingRow({ words, still = false, usingTools = false }: { words: WorkingWords; still?: boolean; usingTools?: boolean }) {
  const contact = useContext(ChatContactContext)
  const bot = botOf(contact)
  const session = contact !== null && bot === null
  const reduced = useReducedMotion()
  const waiting = words.text === thinkingWords
  const typing = words.text === typingWords
  const expression = words.text === reconnectingWords ? 'disconnected'
    : words.text === stoppingWords ? 'stopping'
    : bot?.activity === 'needsYou' ? 'needs-approval' : usingTools ? 'working' : 'thinking'
  const elapsed = useReplyElapsed(still ? null : words.since ?? null)
  const row = useRef<HTMLSpanElement>(null)
  useLayoutEffect(() => glideCapsule(row.current, reduced))
  return (
    <span ref={row} dir="ltr" data-tone={expression} className="working-row flex h-7 min-w-0 items-center gap-2 text-[13px] text-secondary-ink" data-phase={waiting ? 'waiting' : typing ? 'typing' : 'activity'} data-moving={(!still && !reduced) || undefined}>
      {bot ? <AgentAvatar contact={{ ...bot, activity: still || reduced ? 'idle' : 'working' }} ioState={expression} size={26} showsStatus={false} className="reply-face" />
        : session && <SessionMark />}
      {!session && (waiting || typing) ? (
        <span role="status" aria-live="polite" aria-atomic="true" className="inline-flex min-w-0 items-center">
          {waiting ? (
            <>
              <span className="sr-only">{bot?.name ?? 'Assistant'} is working</span>
              <Dots className="pe-1" />
            </>
          ) : <span className="reply-typing text-[15px] leading-[22px]">{typingWords}</span>}
        </span>
      ) : <Words words={words} reduced={reduced} dots={bot !== null && !still && !reduced} />}
      {elapsed && (
        // Not part of the status: a screen reader would say every second.
        <span role="timer" dir="ltr" title="Total reply time" aria-label={`Total reply time, ${elapsed.spoken}`} className="working-time shrink-0 text-secondary-ink tabular-nums">
          {elapsed.text}
        </span>
      )}
    </span>
  )
}

// The local app exposes only an ephemeral cancellation token, never the command or its output.
// Stop Reply remains a separate action. A stale click cannot cancel the next command.
function StopMacCommand() {
  const [token, setToken] = useState<string>()
  useEffect(() => {
    const read = () => setToken(document.documentElement.dataset.macCommand)
    document.addEventListener('iolite:command', read)
    read()
    return () => document.removeEventListener('iolite:command', read)
  }, [])
  const button = useRef<HTMLButtonElement>(null)
  const reduced = useReducedMotion()
  useLayoutEffect(() => glideCapsule(button.current, reduced), [token, reduced])
  if (!token) return null
  return (
    <button ref={button} type="button" aria-label="Stop command" data-stop-command={token} title="Stop just this command on your Mac"
      className="relative z-10 inline-flex h-7 shrink-0 cursor-pointer items-center gap-1.5 rounded-full bg-primary/10 px-2.5 text-xs font-medium text-primary hover:bg-primary/15 focus-visible:ring-2 focus-visible:ring-ring">
      <span className="size-2 rounded-[2px] bg-current" aria-hidden="true" />
      <span>Stop<span className="stop-what"> command</span></span>
    </button>
  )
}

/**
 * The waiting line of a chat's running turn. `steps`: what opens under it when you press it, and only
 * then; `simple` names the tools and nothing more. `onFolded`: that list has closed. A Bot's line is a
 * small bubble, as tall as one line of a message and where the message will be: the finished reply opens
 * out of it (`arrivalMotion.ts`). This is app UI and stays
 * on the left. The question, response and dynamic tool targets have their own direction.
 */
export function WorkingLine({ words, steps, simple = false, agentName, still, onFolded }: { words: WorkingWords; steps: readonly ToolStep[] | null; simple?: boolean; agentName: string; still: boolean; onFolded?: () => void }) {
  const [opened, setOpened] = useOpenedRun(steps)
  const open = opened && steps !== null
  const count = !steps ? 0 : simple ? toldSteps(steps).length : steps.length
  const listId = useId()
  const capsule = botOf(useContext(ChatContactContext)) !== null
  const head = useRef<HTMLDivElement>(null)
  // On its way out, while it can still be measured.
  useLayoutEffect(() => {
    const line = head.current
    if (!capsule || !line) return
    return () => leaveCapsule(line)
  }, [capsule])
  return (
    <div dir="ltr" data-open={open} className="activity-line flex w-full min-w-0 flex-col">
      {/* Dots alone sit tight in the bubble. Its time needs the room words have, or it touches the round end. */}
      {/* The button lies over the line instead of holding it, so the face isn't drawn again when the first step gives it something to open. */}
      <div
        ref={head}
        className={cn(
          'group/head relative flex w-fit min-w-0 items-center gap-2',
          capsule
            ? ['reply-capsule bubble-incoming max-w-full rounded-bubble bg-bubble py-[5px] ps-1.5', words.text === thinkingWords && !steps ? 'pe-1.5 has-[.working-time]:pe-3.5' : 'pe-3.5']
            : ['-ms-1.5 max-w-[calc(100%+0.375rem)] rounded-lg px-1.5', steps && 'hover:bg-bubble']
        )}
      >
        <WorkingRow words={words} still={still} usingTools={steps?.some(step => step.state === 'running')} />
        {steps && (
          <>
            {count > 1 && <span aria-hidden="true" className="activity-count shrink-0 text-[11.5px] text-secondary-ink tabular-nums">{count}</span>}
            <ChevronRight aria-hidden="true" className="activity-chevron size-3 shrink-0 text-secondary-ink opacity-70" />
            <button
              type="button"
              aria-expanded={open}
              aria-controls={open ? listId : undefined}
              aria-label={`${agentName}’s steps so far, ${count}`}
              onClick={() => setOpened(!open)}
              className={cn('absolute inset-0 cursor-pointer outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 pointer-coarse:-inset-y-2', capsule ? 'rounded-bubble' : 'rounded-lg')}
            />
          </>
        )}
        {steps?.some(step => step.state === 'running' && (step.name === 'mac_run' || step.name === 'request_mac_action')) && <StopMacCommand />}
      </div>
      {steps && (
        <WorkFold id={listId} open={open} onClosed={onFolded} label="Steps so far" className={workRows}>
          {simple ? <UsedTools tools={usedTools(steps)} /> : <StepList steps={steps} />}
        </WorkFold>
      )}
    </div>
  )
}

/** Seconds before the time shows: one starting at 0 reads as a stalled clock. */
const firstShown = 5

/** How long the running reply has gone, after the working words: "25s". */
export function useReplyElapsed(since: number | null): { text: string; spoken: string } | null {
  const [, tick] = useState(0)
  useEffect(() => {
    if (since === null) return
    let timer: ReturnType<typeof setTimeout>
    // On the reply's own seconds, so none is skipped or shown twice.
    const next = () => {
      timer = setTimeout(() => {
        tick((count) => count + 1)
        next()
      }, 1000 - ((((Date.now() - since) % 1000) + 1000) % 1000) + 5)
    }
    next()
    return () => clearTimeout(timer)
  }, [since])
  if (since === null) return null
  const seconds = Math.floor((Date.now() - since) / 1000)
  if (seconds < firstShown) return null
  // A whole minute keeps its seconds, so the line doesn't shrink for one of them.
  const whole = seconds % 60 === 0 && seconds < 3600 ? ' 0s' : ''
  return { text: `${shownSeconds(seconds)}${whole}`, spoken: spokenSeconds(seconds) }
}
