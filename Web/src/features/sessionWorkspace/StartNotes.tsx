/** What the start page says about files a reload loses, and what it offers before there are sessions. */
import { Bookmark, type LucideIcon, Paperclip, PenLine } from 'lucide-react'
import { useModel } from '@/model/observable'
import type { StartFileKeeper } from './startFileKeeper'

const textButton = 'shrink-0 cursor-pointer rounded-md px-1.5 py-1 text-ink outline-none hover:bg-ink/5 focus-visible:ring-2 focus-visible:ring-ring pointer-coarse:min-h-11'

/** Two names, then how many more. Each reads its own way, so an Arabic one doesn't turn the sentence around. */
function Names({ names }: { names: string[] }) {
  return names.slice(0, 2).map((name, index) => (
    <span key={index}>
      {index > 0 && ', '}
      <bdi className="font-medium text-ink">{name}</bdi>
      {index === 1 && names.length > 2 && ` and ${names.length - 2} more`}
    </span>
  ))
}

/** Files from before a reload that have to be added again, until you've read it. Nothing when all came back. */
export function LostFiles({ keeper, profile, unread = false }: { keeper: StartFileKeeper; profile: string; unread?: boolean }) {
  useModel(keeper)
  const lost = keeper.lostNames(profile)
  if (lost.length === 0 && !unread) return null
  return (
    <div role="alert" className="session-fade flex items-start gap-2 px-3 pt-2 text-[13px] leading-[18px] text-secondary-ink">
      <p className="min-w-0 flex-1 py-1 wrap-anywhere">
        {lost.length > 0
          ? <><Names names={lost} /> couldn’t be restored. Add {lost.length === 1 ? 'it' : 'them'} again before you send.</>
          : 'Files you attached before couldn’t be checked. Add them again if you still need them.'}
      </p>
      <button type="button" onClick={() => keeper.forgetLost(profile)} className={textButton}>Dismiss</button>
    </div>
  )
}

export function StartFileNotes({ keeper, profile }: { keeper: StartFileKeeper; profile: string }) {
  useModel(keeper)
  const unkept = keeper.unkeptNames(profile)
  return (
    <>
      <LostFiles keeper={keeper} profile={profile} unread={keeper.readFailed} />
      {unkept.length > 0 && (
        <p role="status" className="session-fade px-3 pt-2 text-[13px] leading-[18px] wrap-anywhere text-secondary-ink">
          <Names names={unkept} /> can’t be kept in this browser. If you reload before sending, add {unkept.length === 1 ? 'it' : 'them'} again.
        </p>
      )}
    </>
  )
}

/** Before the first session, in the recent ones' place. None of these sends anything. */
export function StartActions({ attach, prompts, plan }: { attach: () => void; prompts: () => void; plan: () => void }) {
  const action = (Icon: LucideIcon, label: string, run: () => void) => (
    <button type="button" onClick={run}
      className="flex h-9 cursor-pointer items-center gap-2 rounded-full border border-ink/10 px-3.5 text-[13px] text-secondary-ink outline-none hover:bg-ink/5 hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 motion-safe:transition-colors pointer-coarse:h-11">
      <Icon className="size-4 shrink-0" aria-hidden="true" />
      {label}
    </button>
  )
  return (
    <div role="group" aria-label="Ways to start" className="session-fade mt-6 flex flex-wrap justify-center gap-2">
      {action(Paperclip, 'Attach files', attach)}
      {action(Bookmark, 'Saved prompts', prompts)}
      {action(PenLine, 'Plan a task', plan)}
    </div>
  )
}
