/**
 * An earlier chat's messages for its reader, and the older pages above them: one when asked, or
 * several in a row while Find has no match. Pages read by a search show together once it ends, so
 * the chat is drawn again once and not per page.
 */
import { useCallback, useEffect, useRef, useState } from 'react'
import { announce } from '@/components/announce'
import { describeError } from '@/gateway/errors'
import { earlierProblem } from '@/features/thread/earlierTranscript'
import type { EarlierChat, EarlierTranscript } from '@/model/chat/earlierChat'
import { readEarlierChat, readOlderMessages } from '@/model/chat/freshChat'
import type { TranscriptItem } from '@/model/chat/transcriptItem'
import { type Contact, profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'

/** The most pages one search reads before it asks to go on: 500 messages each, all drawn. */
export const searchPages = 6

export interface OlderMessages {
  hasMore: boolean
  /** The chat goes back further, but the gateway gave no way to read it. */
  isCutOff: boolean
  /** A page asked for by hand is on its way. */
  loading: boolean
  /** Older pages are being read for Find. */
  searching: boolean
  /** Why the last try failed. */
  problem: string | null
  load: () => void
  /** Reads older pages, one at a time, until one holds what `found` looks for, or `searchPages` of them. */
  search: (found: (items: readonly TranscriptItem[]) => boolean) => void
  /** Ends a search. What it read by then stays. */
  stop: () => void
}

type Phase = 'idle' | 'loading' | 'searching'

export function useEarlierPages(gateway: GatewayModel, contact: Contact, earlier: EarlierChat) {
  const [transcript, setTranscript] = useState<EarlierTranscript | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const [state, setState] = useState<{ phase: Phase; problem: string | null } | null>(null)
  // The chat it is, not the entry for it: a list read again makes new entries for the same chats.
  const chat = useRef(earlier)
  const { id } = earlier
  // The Bot it is, too: its entry is made again as the list updates, which mustn't drop the pages loaded.
  const bot = useRef(contact)
  bot.current = contact
  const profile = profileOf(contact)
  /** Goes up with each chat shown, so an answer for the one before is dropped. */
  const showing = useRef(0)
  const shown = useRef<EarlierTranscript | null>(null)
  /** The pages being read, and what's read so far. An answer for any other run is dropped. */
  const run = useRef<{ phase: Phase; read: EarlierTranscript } | null>(null)
  /** The last page asked for: a search stopped and started again doesn't ask for it twice. */
  const asked = useRef<{ from: EarlierTranscript; page: Promise<EarlierTranscript> } | null>(null)

  const show = (read: EarlierTranscript | null) => {
    shown.current = read
    setTranscript(read)
  }

  const reload = useCallback(() => {
    const turn = ++showing.current
    run.current = null
    asked.current = null
    setProblem(null)
    show(null)
    setState(null)
    readEarlierChat(gateway, bot.current, { ...chat.current, id }).then(
      (read) => turn === showing.current && show(read),
      (error: unknown) => turn === showing.current && setProblem(earlierProblem(error, gateway.isDemo || !!gateway.onlineLink))
    )
    // eslint-disable-next-line react-hooks/exhaustive-deps -- another profile has other chats under the same id
  }, [gateway, contact.id, profile, id])
  useEffect(() => {
    reload()
    const turn = showing
    const reading = run
    return () => {
      turn.current++
      reading.current = null
    }
  }, [reload])

  const pageBefore = (from: EarlierTranscript) => {
    if (asked.current?.from === from) return asked.current.page
    const mine = { from, page: readOlderMessages(gateway, bot.current, { ...chat.current, id }, from) }
    asked.current = mine
    mine.page.catch(() => {
      if (asked.current === mine) asked.current = null
    })
    return mine.page
  }

  const readOn = async (phase: Phase, pages: number, found: (items: readonly TranscriptItem[]) => boolean) => {
    const from = shown.current
    if (!from?.nextCursor || run.current) return
    const mine = { phase, read: from }
    run.current = mine
    setState({ phase, problem: null })
    let failure: string | null = null
    try {
      for (let count = 0; count < pages && mine.read.nextCursor; count++) {
        const before = mine.read
        const read = await pageBefore(before)
        if (run.current !== mine) return
        mine.read = read
        if (found(read.items.slice(0, read.items.length - before.items.length))) break
      }
    } catch (error) {
      if (run.current !== mine) return
      const online = gateway.isDemo || !!gateway.onlineLink
      failure = online ? `Couldn’t load older messages: ${describeError(error)}` : earlierProblem(error, false)
    }
    run.current = null
    show(mine.read)
    setState({ phase: 'idle', problem: failure })
    if (phase === 'loading' && !failure) announce(mine.read.isCut ? 'Older messages loaded' : 'Older messages loaded. This is the start of the chat.')
  }

  const hasMore = !!transcript?.nextCursor
  const older: OlderMessages | null =
    hasMore || state
      ? {
          hasMore,
          isCutOff: !hasMore && !!transcript?.isCut,
          loading: state?.phase === 'loading',
          searching: state?.phase === 'searching',
          problem: state?.problem ?? null,
          load: () => void readOn('loading', 1, () => false),
          search: (found) => void readOn('searching', searchPages, found),
          stop: () => {
            const mine = run.current
            if (mine?.phase !== 'searching') return
            run.current = null
            show(mine.read)
            setState({ phase: 'idle', problem: null })
          }
        }
      : null
  return { transcript, problem, reload, older }
}
