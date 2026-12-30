/** An earlier chat's messages, read-only, with Find, Copy and Export over just this transcript. Opened by `showEarlierChat` (NewChat.tsx). */
import { ChevronDown, ChevronUp, Copy, Download, LoaderCircle, Search, TextQuote } from 'lucide-react'
import { type CSSProperties, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { toast } from 'sonner'
import { announce } from '@/components/announce'
import { IconButton } from '@/components/IconButton'
import { Button } from '@/components/ui/button'
import { copyText } from '@/features/shell/chatLinks'
import { bubbleJoins } from '@/features/thread/bubbleGroups'
import { dateLabels } from '@/features/thread/dateLabels'
import { earlierMarkdown, earlierMatches, foldEarlier } from '@/features/thread/earlierTranscript'
import { NoticeLine } from '@/features/thread/FoldedLines'
import { ItemView } from '@/features/thread/ItemView'
import type { OlderMessages } from '@/features/thread/useEarlierPages'
import { textDirection } from '@/lib/bidi'
import { exportFileName, exportMimeTypes } from '@/model/chat/chatExport'
import type { EarlierChat, EarlierTranscript } from '@/model/chat/earlierChat'
import { findPlain } from '@/model/search/chatFind'
import { MessageSearch } from '@/model/search/messageSearch'

const sharingNote = 'Tool steps are left out. Check it for anything private before you share it.'

/** Find moves the chat, and looks further back, once typing pauses this long. */
export const findPause = 300

/** The most messages in the page at once. Find, Copy and Export still cover every one loaded. */
export const mountedMost = 200
/** How far Show Earlier and Show Later move. Less than what's mounted, so the message you were at stays. */
export const mountedStep = 100
/** A message Find goes to has at least this many around it, when there are. */
const mountedAround = 10

export function EarlierChatReader({
  earlier,
  transcript,
  botName,
  accent,
  title,
  initialQuery = '',
  onUseContext,
  older = null
}: {
  earlier: EarlierChat
  transcript: EarlierTranscript
  botName: string
  /** The colour your messages have in this Bot's chat. */
  accent: string | null
  /** The name you gave this chat, if you did. */
  title: string | null
  initialQuery?: string
  /** Takes the words selected here, or the message Find is on. */
  onUseContext?: (text: string) => void
  /** Messages before these, a page when asked, or several while Find has no match. `null` when these were all there was to read. */
  older?: OlderMessages | null
}) {
  const items = transcript.items
  const [query, setQuery] = useState(initialQuery)
  // By message, not place: older ones loaded above mustn't move Find to another.
  const [picked, setPicked] = useState<number | null>(null)
  const list = useRef<HTMLDivElement>(null)
  const rows = useRef(new Map<number, HTMLDivElement>())
  const matches = useMemo(() => earlierMatches(query, items), [query, items])
  const matched = useMemo(() => new Set(matches), [matches])
  const labels = useMemo(() => dateLabels(items), [items])
  const current = picked === null ? 0 : Math.max(0, matches.indexOf(picked))
  const shown = matches[current] ?? null
  const searching = MessageSearch.parse(foldEarlier(query)) !== null
  /** The query typing paused on. */
  const [settled, setSettled] = useState(initialQuery)
  const [composing, setComposing] = useState(false)
  const quiet = settled === query && !composing
  /** The query older pages were already searched for without being asked: once each, so a stop or a failure stays. */
  const looked = useRef<string | null>(null)
  /** The oldest match so far, while an older one is looked for. */
  const seeking = useRef<number | null>(null)
  /** Looking past the oldest match came back with nothing. */
  const [noOlder, setNoOlder] = useState(false)
  const count = !searching ? '' : older?.searching && !matches.length ? 'Looking…' : matches.length ? `${current + 1} of ${matches.length}` : 'No matches'

  /** The first message in the page, by message: older ones loaded above mustn't move it. */
  const [top, setTop] = useState(items[0]?.id)
  const lastStart = Math.max(0, items.length - mountedMost)
  const start = Math.min(lastStart, Math.max(0, items.findIndex((item) => item.id === top)))
  const end = Math.min(items.length, start + mountedMost)
  /** A message to keep where it is on screen while others come and go around it. */
  const held = useRef<{ id: number; at: number; focus: boolean } | null>(null)
  /** A message to scroll to once it's in the page. */
  const going = useRef<{ id: number; focus: boolean } | null>(null)
  const asked = useRef(false)

  useLayoutEffect(() => {
    const box = list.current
    const kept = held.current
    const target = going.current
    held.current = null
    going.current = null
    const keptRow = kept && rows.current.get(kept.id)
    if (box && keptRow) {
      const scroller = scrollerOf(box)
      if (scroller) scroller.scrollTop += keptRow.getBoundingClientRect().top - kept.at
      // Reading goes on from here, by keyboard or screen reader too.
      if (kept.focus) keptRow.focus({ preventScroll: true })
    }
    const targetRow = target && rows.current.get(target.id)
    if (targetRow) {
      targetRow.scrollIntoView({ block: 'start' })
      if (target.focus) targetRow.focus({ preventScroll: true })
    }
    // What had the focus can go: a button with the last page or once there's a match, or a message no longer in the page.
    if (asked.current && box && (document.activeElement === document.body || document.activeElement === null)) box.focus({ preventScroll: true })
    asked.current = false
  }, [items, start])

  const moveTo = (next: number, says: boolean) => {
    setTop(items[next].id)
    // Find and older pages say what happened themselves.
    if (says) announce(`Messages ${next + 1} to ${Math.min(items.length, next + mountedMost)} of ${items.length}`)
  }
  /** Shows the messages next to these, with the one at that edge kept in place. */
  const showMore = (direction: -1 | 1, focus: boolean) => {
    const next = Math.min(lastStart, Math.max(0, start + direction * mountedStep))
    const edge = items[direction < 0 ? start : end - 1]
    const row = edge && rows.current.get(edge.id)
    if (!row || next === start) return
    held.current = { id: edge.id, at: row.getBoundingClientRect().top, focus }
    moveTo(next, focus)
  }
  /** Scrolls to a message, wherever it is in the chat. */
  const goTo = (id: number, focus = false) => {
    const at = items.findIndex((item) => item.id === id)
    if (at < 0) return
    const next = Math.min(lastStart, Math.max(0, at - mountedMost / 2))
    const isInside = at >= start && at < end
    const isNearEdge = (at < start + mountedAround && start > 0) || (at >= end - mountedAround && end < items.length)
    if (next !== start && (!isInside || isNearEdge)) {
      going.current = { id, focus }
      asked.current = !!list.current?.contains(document.activeElement)
      moveTo(next, focus)
      return
    }
    const row = rows.current.get(id)
    row?.scrollIntoView({ block: 'start' })
    if (focus) row?.focus({ preventScroll: true })
  }

  // Older messages arrived above. Read from the oldest, some of them show at once; from further
  // down they wait behind Show Earlier, so what you were reading isn't taken out of the page.
  const first = useRef(items[0]?.id)
  useLayoutEffect(() => {
    const before = first.current
    first.current = items[0]?.id
    if (before === items[0]?.id) return
    if (before === undefined) return setTop(items[0]?.id)
    if (items[start]?.id !== before) return
    const dropped = rows.current.get(items[start + mountedMost - mountedStep]?.id)
    const scroller = list.current && scrollerOf(list.current)
    if (dropped && scroller && dropped.getBoundingClientRect().top < scroller.getBoundingClientRect().bottom) return
    showMore(-1, false)
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only when messages arrive
  }, [items])

  useEffect(() => setPicked(shown), [shown, picked])
  useEffect(() => {
    if (quiet || composing) return
    const timer = setTimeout(() => setSettled(query), findPause)
    return () => clearTimeout(timer)
  }, [query, quiet, composing])
  useEffect(() => {
    if (quiet && shown !== null) goTo(shown)
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only for another match, not for messages that come and go
  }, [shown, quiet])

  const lookFurther = () => older?.search((page) => earlierMatches(query, page).length > 0)
  const noMatch = searching && matches.length === 0
  const canLook = noMatch && quiet && !!older?.hasMore && !older.loading && !older.searching
  useEffect(() => {
    if (!canLook || looked.current === query) return
    looked.current = query
    lookFurther()
    // eslint-disable-next-line react-hooks/exhaustive-deps -- once for each query, whatever else is new
  }, [canLook, query])

  const isLooking = !!older?.searching
  useEffect(() => {
    if (isLooking || seeking.current === null) return
    const at = matches.indexOf(seeking.current)
    seeking.current = null
    // The nearest of the older ones.
    if (at > 0) setPicked(matches[at - 1])
    else setNoOlder(true)
  }, [isLooking, matches])

  const changeQuery = (next: string) => {
    seeking.current = null
    looked.current = null
    older?.stop()
    setNoOlder(false)
    setQuery(next)
    setPicked(null)
  }

  const step = (by: number) => {
    if (!matches.length) return
    if (isLooking) {
      // Going back again waits for the one being looked for; going forward gives it up.
      if (by < 0) return
      seeking.current = null
      older?.stop()
    }
    setNoOlder(false)
    if (by < 0 && current === 0 && older?.hasMore && !older.loading) {
      seeking.current = shown
      lookFurther()
      return
    }
    const next = (current + by + matches.length) % matches.length
    setPicked(matches[next])
    // Again even when it's the same one, after scrolling away from an only match.
    goTo(matches[next])
  }
  const copy = async () => {
    if (await copyText(earlierMarkdown(earlier, transcript, botName, title))) toast('Copied as Markdown', { description: sharingNote })
    else toast('Couldn’t copy. Use Export instead.')
  }
  const save = () => {
    download(earlierMarkdown(earlier, transcript, botName, title), exportFileName('markdown', botName, new Date(earlier.endedAt)))
    toast('Exported as Markdown', { description: sharingNote })
  }
  const addToMessage = () => {
    const selection = window.getSelection()
    const inside = selection && list.current?.contains(selection.anchorNode) && list.current.contains(selection.focusNode)
    const found = items.find((item) => item.id === shown)
    const text = (inside ? selection.toString().trim() : '') || (found ? findPlain(found) : null)
    if (text) onUseContext?.(text)
    else toast('Select some words, or find a message first.')
  }

  const noneYet = noMatch && !!older?.hasMore
  const findsOlder = !!older && (noneYet || isLooking || noOlder)
  const lookOrStop = () => {
    if (isLooking) {
      seeking.current = null
      older?.stop()
      return
    }
    asked.current = true
    setNoOlder(false)
    seeking.current = shown
    lookFurther()
  }
  const loadOlder = () => {
    asked.current = true
    older?.load()
  }
  /** The date the first message here falls under, when its line is above it. */
  const dateAbove = (index: number) => (labels.has(items[index].id) ? undefined : labels.get(items.slice(0, index).findLast((item) => labels.has(item.id))?.id ?? NaN))
  if (items.length === 0 && !older?.hasMore) return <NoticeLine text="Nothing was said in this chat." />
  return (
    <>
      <div className="sticky -top-4 z-10 -mx-5 -my-2 flex flex-wrap items-center gap-1 bg-floating px-5 py-2">
        <div role="search" aria-label="Find in this earlier chat" className="flex min-w-0 flex-1 items-center gap-1">
          <label className="flex h-9 min-w-0 flex-1 items-center gap-2 rounded-full bg-selection px-3 focus-within:ring-2 focus-within:ring-ring/50 pointer-coarse:h-11">
            <Search className="size-3.5 shrink-0 text-secondary-ink" aria-hidden="true" />
            <input
              value={query}
              dir={query ? textDirection(query) : undefined}
              placeholder="Find in this chat"
              aria-label="Find in this chat"
              autoComplete="off"
              spellCheck={false}
              enterKeyHint="search"
              className="min-w-0 flex-1 bg-transparent text-[13px] text-ink outline-none placeholder:text-secondary-ink"
              onChange={(event) => changeQuery(event.target.value)}
              onCompositionStart={() => setComposing(true)}
              onCompositionEnd={() => setComposing(false)}
              onKeyDown={(event) => {
                if (event.key === 'Enter') {
                  // The sheet is a form: Return would press Done.
                  event.preventDefault()
                  if (event.nativeEvent.isComposing) return
                  // Before the pause, Return shows the first match instead of passing it.
                  if (quiet) step(event.shiftKey ? -1 : 1)
                  else setSettled(query)
                }
              }}
            />
            <span role="status" className="shrink-0 text-[12px] text-secondary-ink tabular-nums">
              {count}
            </span>
          </label>
          {searching && (
            <>
              <IconButton label="Previous match" look="plain" size={32} icon={ChevronUp} className="pointer-coarse:size-11!" disabled={!matches.length} onClick={() => step(-1)} />
              <IconButton label="Next match" look="plain" size={32} icon={ChevronDown} className="pointer-coarse:size-11!" disabled={!matches.length} onClick={() => step(1)} />
            </>
          )}
        </div>
        {/* Pressing it mustn't clear the words selected. */}
        {onUseContext && <IconButton label="Add to Message" tip="Add the selected words to your message" look="plain" size={32} icon={TextQuote} className="pointer-coarse:size-11!" onMouseDown={(event) => event.preventDefault()} onClick={addToMessage} />}
        <IconButton label="Copy Markdown" look="plain" size={32} icon={Copy} className="pointer-coarse:size-11!" onClick={() => void copy()} />
        <IconButton label="Export" tip="Export as Markdown" look="plain" size={32} icon={Download} className="pointer-coarse:size-11!" onClick={save} />
        {findsOlder && (
          <OlderRow older={older} onLoad={loadOlder} onLook={older.hasMore ? lookOrStop : undefined} hint={isLooking ? 'Looking through older messages…' : noneYet ? 'No matches in the messages loaded so far.' : 'No older matches in the messages loaded so far.'} />
        )}
        {older?.isCutOff && noMatch && <p role="status" className="w-full text-center text-[12.5px] text-secondary-ink">{cutOffNote}</p>}
      </div>
      {start > 0 ? (
        <MoreRow label="Show Earlier Messages" onMore={() => showMore(-1, true)} endLabel="Go to Oldest" onEnd={() => goTo(items[0].id, true)} date={dateAbove(start)} />
      ) : (
        older && !findsOlder && <OlderRow older={older} onLoad={loadOlder} />
      )}
      <div ref={list} tabIndex={-1} role="group" aria-label={items.length > mountedMost ? `Messages ${start + 1} to ${end} of ${items.length}` : 'Messages'} className="bot-chat flex flex-col gap-4 outline-none [overflow-anchor:none]" data-tinted={!!accent || undefined} style={accent ? { '--bot-accent': accent } as CSSProperties : undefined}>
        {items.slice(start, end).map((item, offset) => {
          const index = start + offset
          const joined = bubbleJoins(items, index, { dates: labels, newLine: null, showingTools: true })
          return (
            <div
              key={item.id}
              ref={(row) => {
                if (row) rows.current.set(item.id, row)
                else rows.current.delete(item.id)
              }}
              tabIndex={-1}
              aria-current={item.id === shown || undefined}
              className="relative flex outline-none scroll-mt-20 flex-col gap-4"
            >
              {matched.has(item.id) && (
                <span
                  aria-hidden="true"
                  className={`pointer-events-none absolute inset-y-0 -left-2.5 rounded-full ${item.id === shown ? 'w-1 bg-found-border' : 'w-[3px] bg-found-border/45'}`}
                />
              )}
              {labels.has(item.id) && <p className="text-center text-[12px] text-secondary-ink">{labels.get(item.id)}</p>}
              <ItemView item={item} scope={`earlier:${earlier.id}`} agentName={botName} joinsAbove={joined.above} joinsBelow={joined.below} />
            </div>
          )
        })}
      </div>
      {end < items.length && <MoreRow label="Show Later Messages" onMore={() => showMore(1, true)} endLabel="Go to Newest" onEnd={() => goTo(items[items.length - 1].id, true)} />}
    </>
  )
}

/** The way to loaded messages that aren't in the page, at either end of those that are. The browser mustn't hold on to it, as the reader keeps the place itself. */
function MoreRow({ label, onMore, endLabel, onEnd, date }: { label: string; onMore: () => void; endLabel: string; onEnd: () => void; date?: string }) {
  return (
    <div className="flex min-h-8 w-full flex-wrap items-center justify-center gap-x-3 gap-y-1.5 [overflow-anchor:none] pointer-coarse:min-h-11">
      <Button type="button" variant="outline" size="sm" onClick={onMore} className="rounded-full pointer-coarse:h-11">
        {label}
      </Button>
      <Button type="button" variant="ghost" size="sm" onClick={onEnd} className="rounded-full pointer-coarse:h-11">
        {endLabel}
      </Button>
      {date && <p className="w-full text-center text-[12px] text-secondary-ink">{date}</p>}
    </div>
  )
}

const cutOffNote = 'This chat goes back further, but the gateway can’t load the rest.'

/** Load Older Messages, above the oldest one here, or under Find with a hint and Keep Looking when older pages are searched. Keeps its height at the chat's start, so nothing below moves. */
function OlderRow({ older, onLoad, onLook, hint }: { older: OlderMessages; onLoad: () => void; onLook?: () => void; hint?: string }) {
  const { loading, searching } = older
  return (
    <div className="flex min-h-8 w-full flex-wrap items-center justify-center gap-x-3 gap-y-1.5 text-center text-[12.5px] text-secondary-ink [overflow-anchor:none] pointer-coarse:min-h-11">
      {hint && (
        <p role="status" className="flex items-center gap-1.5">
          {searching && <LoaderCircle className="size-3.5 animate-spin motion-reduce:animate-none" aria-hidden="true" />}
          {hint}
        </p>
      )}
      {older.problem && <p role="alert" className="text-danger">{older.problem}</p>}
      {/* One button for both, so it keeps the focus. */}
      {onLook && !loading && (
        <Button type="button" variant="outline" size="sm" onClick={onLook} className="rounded-full pointer-coarse:h-11">
          {searching ? 'Stop' : older.problem ? 'Try Again' : 'Keep Looking'}
        </Button>
      )}
      {!older.hasMore ? (
        <p>{older.isCutOff ? cutOffNote : 'This is the start of the chat.'}</p>
      ) : (
        !searching && (
          // Not turned off while it loads, which would drop the focus.
          <Button type="button" variant="outline" size="sm" aria-disabled={loading} aria-busy={loading} onClick={() => !loading && onLoad()} className="rounded-full pointer-coarse:h-11">
            {loading && <LoaderCircle className="size-3.5 animate-spin motion-reduce:animate-none" aria-hidden="true" />}
            {loading ? 'Loading older messages…' : older.problem && !onLook ? 'Try Again' : 'Load Older Messages'}
          </Button>
        )
      )}
    </div>
  )
}

/** What scrolls the reader: the sheet it's in. */
function scrollerOf(element: HTMLElement): HTMLElement | null {
  for (let parent = element.parentElement; parent; parent = parent.parentElement) {
    if (/auto|scroll/.test(getComputedStyle(parent).overflowY)) return parent
  }
  return null
}

function download(content: string, name: string) {
  const url = URL.createObjectURL(new Blob([content], { type: exportMimeTypes.markdown }))
  const link = document.createElement('a')
  link.href = url
  link.download = name
  link.style.display = 'none'
  document.body.appendChild(link)
  link.click()
  link.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}
