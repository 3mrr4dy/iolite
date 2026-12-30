/**
 * Port of UsualUI/Thread/DictationControls.swift (`MicButton`, `DictationCancelButton`,
 * `DictationWaveform`) and DictateKey.swift, for gateway dictation, the only kind on the web.
 *
 * The mic in the message box: press it to dictate and again to stop. While you talk a ✕ and a
 * waveform sit beside it; in the last 15 seconds a ring runs down around Stop; while the gateway
 * transcribes, a spinner takes its place. ⌃⌘M (Ctrl+Alt+M elsewhere; the browser keeps ⌘D) does
 * the same: press it, or hold it while you talk and let go to stop. Escape is the ✕.
 *
 * With `text` and `onChange` the words go into the box as you speak, after what's there, and typing
 * stops dictation rather than be written over. With `onText` alone, the words arrive when you stop.
 */
import { LoaderCircle, Mic, Square, X } from 'lucide-react'
import { useEffect, useLayoutEffect, useMemo, useRef } from 'react'
import { announce } from '@/components/announce'
import { Button } from '@/components/ui/button'
import { Popover, PopoverAnchor, PopoverContent } from '@/components/ui/popover'
import { BoxButton } from '@/features/composer/boxButton'
import { useEscape } from '@/features/composer/escape'
import { isAppleKeyboard, withShortcut } from '@/features/shell/keyboard'
import { useShortcut } from '@/features/shell/useShortcuts'
import { LevelBars } from '@/features/voice/LevelBars'
import { cn } from '@/lib/utils'
import { profileOf } from '@/model/contact'
import type { DraftEntry } from '@/model/drafts'
import { useModel } from '@/model/observable'
import { useGateway } from '@/model/react'
import { Dictation } from '@/model/voice/dictation'
import { voiceServices } from '@/model/voice/services'

/** Held longer than this, letting go of the key stops; a shorter press leaves dictation listening. */
const holdMs = 400

type DictationButtonProps = {
  gatewayId: string
  /** Only persistent drafts can accept a final transcript once the box has gone. */
  draft?: DraftEntry
  /** The buttons' size, the box's own. */
  size: number
  /** The words heard, once you stop (with `text` and `onChange`: the box's whole text). */
  onText: (text: string) => void
  disabled?: boolean
  /** The Bot whose speech-to-text hears you; the chat on screen when left out, the gateway's own in a room. */
  contactId?: string | null
  /** The box's text, for live words. */
  text?: string
  /** Writes the box's whole text as words arrive. */
  onChange?: (text: string) => void
  /** Listening or transcribing: the box shouldn't send yet. */
  onActiveChange?: (active: boolean) => void
}

/** A draft can change speech profiles without changing its conversation (e.g. a new session). */
export function DictationButton(props: DictationButtonProps) {
  const gateway = useGateway(props.gatewayId)
  const id = props.contactId === undefined ? gateway?.visibleContactId : props.contactId
  const contact = id ? gateway?.contact(id) : null
  const profile = contact && contact.kind !== 'room' ? profileOf(contact) : null
  const live = props.text !== undefined && props.onChange !== undefined
  return <DraftDictation key={JSON.stringify([props.gatewayId, id, profile, live])} {...props} gateway={gateway} profile={profile} live={live} />
}

function DraftDictation(props: DictationButtonProps & { gateway: ReturnType<typeof useGateway>; profile: string | null; live: boolean }) {
  const { gateway, profile, draft, live, size, onText, disabled, text, onChange, onActiveChange } = props
  const dictation = useModel(useMemo(() => new Dictation(() => (gateway ? voiceServices(gateway).transcriber : null)), [gateway]))
  const latest = useRef({ text: text ?? '', onChange, shadow: '' })
  const releaseKey = useRef<(() => void) | null>(null)
  const { state } = dictation

  // Release the old draft before another profile or conversation can receive callbacks.
  useLayoutEffect(() => () => {
    releaseKey.current?.()
    dictation.leave(draft)
  }, [dictation, draft])
  useLayoutEffect(() => {
    latest.current.onChange = onChange
  }, [onChange])
  useLayoutEffect(() => {
    if (!live || text === undefined) return
    latest.current.text = text
    dictation.boxChanged(text)
  }, [dictation, live, text])
  useEffect(() => onActiveChange?.(dictation.isActive), [dictation.isActive, onActiveChange])
  useEffect(() => {
    if (dictation.announcement) announce(dictation.announcement)
  }, [dictation.announcement])
  // Without a box to write into, the words go out once they're final.
  const wasActive = useRef(false)
  useEffect(() => {
    if (wasActive.current && state.kind === 'idle' && !live && latest.current.shadow) onText(latest.current.shadow)
    if (state.kind === 'idle' || !dictation.isActive) latest.current.shadow = ''
    wasActive.current = dictation.isActive
  }, [state.kind, dictation.isActive, live, onText])
  useEffect(() => {
    if (state.kind === 'listening') announce('Listening')
    else if (state.kind === 'transcribing') announce('Transcribing')
  }, [state.kind])

  const start = () => {
    if (disabled || !gateway) return
    if (live) {
      dictation.start(
        latest.current.text,
        profile,
        () => latest.current.text,
        (next) => {
          latest.current.text = next
          latest.current.onChange?.(next)
        }
      )
    } else {
      dictation.start(
        '',
        profile,
        () => latest.current.shadow,
        (next) => (latest.current.shadow = next)
      )
    }
  }

  useShortcut(
    'dictate',
    (event) => {
      if (event.repeat) return
      releaseKey.current?.()
      if (dictation.isListening) return dictation.stop()
      if (dictation.isActive) return
      const at = performance.now()
      start()
      const up = (release: KeyboardEvent) => {
        if (release.code !== event.code) return
        releaseKey.current?.()
        if (performance.now() - at >= holdMs && dictation.isListening) dictation.stop()
      }
      releaseKey.current = () => {
        window.removeEventListener('keyup', up)
        releaseKey.current = null
      }
      window.addEventListener('keyup', up)
    },
    !disabled && !!gateway
  )

  const problem = state.kind === 'denied' || state.kind === 'failed' ? state.message : null
  const listening = dictation.isListening
  const transcribing = state.kind === 'transcribing'
  const label = listening ? 'Stop dictation' : 'Dictate through your gateway'

  return (
    <Popover open={!!problem} onOpenChange={(open) => !open && dictation.dismissProblem()}>
      <PopoverAnchor asChild>
        <div className={cn('flex min-w-0 items-center gap-2', dictation.isActive && 'flex-1')} data-slot="dictation">
          {dictation.isActive && (
            <>
              <CancelButton label={transcribing ? 'Cancel transcription' : 'Cancel dictation'} size={size} cancel={() => dictation.cancel()} />
              <span role="img" aria-label={transcribing ? 'Transcribing' : 'Listening'} className={cn('flex min-w-0 flex-1 transition-opacity', transcribing ? 'opacity-30' : 'opacity-80')}>
                <LevelBars levels={dictation.levels} height={size - 2} />
              </span>
            </>
          )}
          {transcribing ? (
            <span className="inline-flex shrink-0 items-center justify-center" style={{ width: size, height: size }} role="status" aria-label="Transcribing">
              <LoaderCircle className="size-4 animate-spin text-secondary-ink" aria-hidden="true" />
            </span>
          ) : (
            <span className="relative inline-flex">
              <BoxButton
                label={label}
                tip={withShortcut(label, 'dictate')}
                size={size}
                filled={listening}
                aria-pressed={listening}
                disabled={(disabled || !gateway) && !listening}
                onClick={() => (listening ? dictation.stop() : start())}
                aria-keyshortcuts={isAppleKeyboard() ? 'Control+Meta+M' : 'Control+Alt+M'}
              >
                {listening ? <Square className="size-3 fill-current" aria-hidden="true" /> : <Mic className="size-4" aria-hidden="true" />}
              </BoxButton>
              {dictation.secondsLeft !== null && <CountdownRing fraction={dictation.secondsLeft / Dictation.countdown} />}
            </span>
          )}
        </div>
      </PopoverAnchor>
      <PopoverContent side="top" align="end" className="w-72 text-[13px] leading-snug" role="alert">
        <p className="text-ink">{problem}</p>
        <div className="mt-2 flex justify-end">
          <Button type="button" size="sm" variant="ghost" onClick={() => dictation.dismissProblem()}>
            OK
          </Button>
        </div>
      </PopoverContent>
    </Popover>
  )
}

function CancelButton({ label, size, cancel }: { label: string; size: number; cancel: () => void }) {
  useEscape(cancel)
  return (
    <BoxButton label={label} size={size} onClick={cancel}>
      <X className="size-4" aria-hidden="true" />
    </BoxButton>
  )
}

/** In dictation's last 15 seconds, a ring around Stop runs down. */
function CountdownRing({ fraction }: { fraction: number }) {
  const radius = 20
  const length = 2 * Math.PI * radius
  return (
    <svg className="pointer-events-none absolute -inset-[3px] -rotate-90" viewBox="0 0 42 42" aria-hidden="true">
      <circle cx="21" cy="21" r={radius} fill="none" stroke="currentColor" strokeOpacity={0.6} strokeWidth={2} strokeLinecap="round" strokeDasharray={length} strokeDashoffset={length * (1 - Math.max(0, Math.min(1, fraction)))} className="text-ink transition-[stroke-dashoffset] duration-250 ease-linear" />
    </svg>
  )
}
