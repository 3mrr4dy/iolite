/**
 * The end of a running chat: the waiting line, and the reply being written, in the bubble the
 * finished message will have. It alone listens for the
 * reply's words (`ChatThread.streaming`), so the rest of the conversation isn't built again for them.
 *
 * Unfinished words do nothing: links are words, pictures their description, code and tables have no
 * buttons, and files, widgets and diagrams wait for the finished message, which `ItemView` draws.
 */
import { type ComponentProps, memo, type RefObject, useContext, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { defaultRehypePlugins } from 'streamdown'
import { useChatPreferences } from '@/features/settings/chatPreferences'
import { useFreshInk } from '@/features/thread/freshInk'
import { AgentBubble } from '@/features/thread/ItemView'
import { useReducedMotion } from '@/features/shell/navigation'
import { isProse, ReplyMarkdown } from '@/features/thread/ReplyMarkdown'
import { UnfinishedLink } from '@/features/thread/PreviewLink'
import { OpenedRunsContext } from '@/features/thread/StepLines'
import { rehypeDirection } from '@/features/thread/messageDirection'
import { streamingMarkdown, usePaused, useRevealed } from '@/features/thread/replyStream'
import { startsRight, StreamingBlocks } from '@/features/thread/streamingBlocks'
import { type WorkingWords, continuingWords, stoppingWords, thinkingWords, typingWords } from '@/features/thread/transcriptRows'
import { WorkingLine } from '@/features/thread/WorkingLine'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import type { ChatThread } from '@/model/chat/ChatThread'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { useModel } from '@/model/observable'

/** `CodeBlock` without its buttons and colours. */
function Code(props: ComponentProps<'code'> & { 'data-block'?: unknown }) {
  if (!('data-block' in props)) return <code dir="ltr">{props.children}</code>
  const language = /language-([\w+#.-]+)/.exec(props.className ?? '')?.[1]
  return (
    <figure dir="ltr" className="thread-code my-1 overflow-hidden rounded-[12px] border border-border bg-code-fill">
      <figcaption className="flex h-8 items-center pr-1.5 pl-3 text-[12px] text-secondary-ink">{language ?? 'Code'}</figcaption>
      <pre className="thin-scroll overflow-x-auto px-3 pb-3 font-mono text-[12.5px] leading-[1.55] text-code-ink select-text">
        <code>{String(props.children ?? '').replace(/\n+$/, '')}</code>
      </pre>
    </figure>
  )
}

const components = {
  a: ({ href, dir, children }: ComponentProps<'a'>) => <UnfinishedLink href={href} dir={dir}>{children}</UnfinishedLink>,
  img: ({ alt }: ComponentProps<'img'>) => <bdi>{alt}</bdi>,
  code: Code,
  inlineCode: ({ children }: ComponentProps<'code'>) => <code dir="ltr">{children}</code>,
  table: ({ dir, children }: ComponentProps<'table'>) => (
    // As tall as the finished one, whose tools sit in a row under it (`ReplyTable`), so what follows stays where it is.
    <div className="flex min-w-0 flex-col gap-1">
      <div dir={dir} className="thin-scroll max-w-full overflow-x-auto">
        <table dir={dir}>{children}</table>
      </div>
      <span aria-hidden="true" className="h-7" />
    </div>
  )
}

const rehypePlugins = [...Object.values(defaultRehypePlugins), rehypeDirection]
const oneBlock = (text: string) => [text]

/** One paragraph, list or the like. Only the last changes as words come in; `open` closes the emphasis or code it's in the middle of. `leans`: it stays on the right until its words say otherwise (`startsRight`). */
const Block = memo(function Block({ text, side, open, leans }: { text: string; side?: 'rtl' | 'ltr'; open: boolean; leans: boolean }) {
  return (
    <div dir={leans ? 'rtl' : side} data-leans={leans || undefined}>
      {isProse(open ? text.trimEnd() : text) ? (
        <div className="message-markdown message-text text-ink"><p dir={leans ? 'rtl' : textDirection(text)}>{text}</p></div>
      ) : (
        <ReplyMarkdown mode="streaming" parseIncompleteMarkdown={open} parseMarkdownIntoBlocksFn={oneBlock} controls={false} rehypePlugins={rehypePlugins} components={components} className="message-markdown message-text text-ink">
          {text}
        </ReplyMarkdown>
      )}
    </div>
  )
})

/** An unfinished reply's Markdown. `asked`: the way the message it answers reads, for its first words. */
export function StreamingMarkdown({ text, asked }: { text: string; asked?: 'rtl' | 'ltr' | 'auto' }) {
  const [splitter] = useState(() => new StreamingBlocks())
  const blocks = useMemo(() => {
    let previous: 'rtl' | 'ltr' | undefined
    return splitter
      .split(text)
      .filter((block) => block.trim() !== '')
      .map((block, index, all) => {
        const leans = index === all.length - 1 && startsRight(block, previous ?? asked)
        const own = textDirection(block)
        if (own !== 'auto') previous = own
        // Numbers alone read as the paragraph before them, as in the finished message.
        return { text: block, side: own === 'auto' ? previous : undefined, leans }
      })
  }, [text, asked, splitter])
  return (
    <div className="message-markdown message-text min-w-0">
      {blocks.map((block, index) => (
        <Block key={index} text={block.text} side={block.side} leans={block.leans} open={index === blocks.length - 1} />
      ))}
    </div>
  )
}

/** A list of steps you opened stays with its line while the reply's words come, until you close it. `above`: it was open before the first of them. */
function useHeldList(steps: readonly ToolStep[] | null, shows: boolean) {
  const runs = useContext(OpenedRunsContext)
  const run = steps?.[0]?.id
  const opened = run !== undefined && runs?.has(run) === true
  const [held, setHeld] = useState({ shows, above: shows && opened, list: shows && opened })
  if (held.shows !== shows) setHeld({ shows, above: shows && opened, list: shows && opened })
  else if (shows && opened && !held.list) setHeld({ ...held, list: true })
  return { above: held.above, list: held.list && run !== undefined, folded: () => setHeld((now) => ({ ...now, above: false, list: false })) }
}

/**
 * The end of a running chat: the waiting line, then the reply in its place as its words come, and
 * the waiting line under it when they pause. `streams`: the turn is writing words. `working`: what
 * it's doing, `null` while it waits for you. `steps`: the turn's tools, or in Advanced those used since it last said something.
 * `simple`: those steps open as plain names, without what they worked on. Open, the list stays while the words come.
 * `session`: a Hermes session, whose newest words settle into ink (`useFreshInk`).
 * `still`: the chat lost its gateway, so nothing more is coming for now. `onDrawn`: words of the
 * reply are on screen. `asked`: the way the message it answers reads. `drawnWords`: keeps the words on
 * screen, for the finished message to go on from (`useSealedInPlace`).
 */
export function StreamingReply({
  thread,
  agentName,
  joinsAbove,
  streams,
  working,
  steps,
  simple = false,
  still,
  session = false,
  asked,
  drawnWords,
  onDrawn
}: {
  thread: Pick<ChatThread, 'state' | 'streaming'>
  agentName: string
  joinsAbove: boolean
  streams: boolean
  working: WorkingWords | null
  steps: readonly ToolStep[] | null
  simple?: boolean
  still: boolean
  session?: boolean
  asked?: 'rtl' | 'ltr' | 'auto'
  drawnWords?: RefObject<string>
  onDrawn: () => void
}) {
  useModel(streams ? thread.streaming : null)
  const reduced = useReducedMotion()
  const instant = useChatPreferences().instantSessionStream && session
  const words = useRevealed(streams ? thread.state.draft : '', reduced || instant)
  const text = useMemo(() => streamingMarkdown(words), [words])
  const shows = text.trim() !== ''
  const written = useRef<HTMLElement>(null)
  const settles = session && !reduced && !instant
  useFreshInk(written, text, settles)
  useLayoutEffect(() => {
    // Not emptied here: the finished message comes in the same update that ends these words.
    if (drawnWords && shows) drawnWords.current = settles ? words : ''
  }, [drawnWords, shows, settles, words])
  const paused = usePaused(words, shows, working?.target !== undefined)
  useLayoutEffect(() => {
    if (shows) onDrawn()
  }, [shows, onDrawn])
  // The words take the line's place in one step: one fading over them hides the first of them.
  const listed = shows && !simple ? null : steps
  const holds = useHeldList(listed, shows)
  const waits = working !== null && (!shows || paused || still || working.text === stoppingWords || holds.list)
  const activity = !shows || !working || still || working.text === stoppingWords ? working
    : !paused ? { since: working.since, text: typingWords }
    : working.text === thinkingWords ? { ...working, text: continuingWords } : working
  const line = waits && activity && <WorkingLine key="working" words={activity} steps={listed} simple={simple} agentName={agentName} still={still} onFolded={holds.folded} />
  return (
    <>
      {/* A session's finished work stands before its answer, so a list already open there stays where it is. */}
      {session && holds.above && line}
      {shows && (
        <article key="reply" ref={written} aria-label={`${agentName}, still writing`} aria-busy="true" className={cn('flex w-full min-w-0 flex-col items-start', joinsAbove && '-mt-3')}>
          <AgentBubble joinsAbove={joinsAbove}>
            <StreamingMarkdown text={text} asked={asked} />
          </AgentBubble>
        </article>
      )}
      {!(session && holds.above) && line}
    </>
  )
}
