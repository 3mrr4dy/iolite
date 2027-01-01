/** Naming one account of an app, to rename it or to add one: Hermes takes only plain lowercase names, so it says so as you type. */
import { useEffect, useId, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import type { ConnectorAccount } from '@/model/apps/ConnectorList'
import { aliasProblem, toAlias } from '@/model/apps/connectorSignIn'

export function AliasField({ label, start = '', verb, busy = false, others, save, cancel }: {
  label: string
  start?: string
  verb: string
  busy?: boolean
  /** The app's other accounts, whose names are taken. */
  others: readonly ConnectorAccount[]
  save: (alias: string) => void
  cancel: () => void
}) {
  const [alias, setAlias] = useState(start)
  const input = useRef<HTMLInputElement>(null)
  const noteId = useId()
  const leaving = useRef(cancel)
  useEffect(() => {
    leaving.current = cancel
  })
  useEffect(() => {
    input.current?.select()
    // Ahead of the sheet's own Esc, as in SearchField: it leaves the name, not the sheet.
    const leave = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.isComposing || document.activeElement !== input.current) return
      event.preventDefault()
      event.stopImmediatePropagation()
      leaving.current()
    }
    window.addEventListener('keydown', leave, { capture: true })
    return () => window.removeEventListener('keydown', leave, { capture: true })
  }, [])
  const typed = alias.replace(/-+$/, '')
  const problem = aliasProblem(typed, others)
  const submit = () => {
    if (!busy && !problem) save(typed)
  }
  return (
    <div className="flex flex-col gap-1.5">
      <div className="flex flex-wrap items-center gap-2">
        <Input
          ref={input}
          autoFocus
          autoCapitalize="off"
          autoCorrect="off"
          autoComplete="off"
          spellCheck={false}
          dir="auto"
          aria-label={label}
          aria-describedby={noteId}
          aria-invalid={alias !== '' && problem !== null}
          placeholder="work"
          value={alias}
          readOnly={busy}
          onChange={(event) => setAlias(event.nativeEvent instanceof InputEvent && event.nativeEvent.isComposing ? event.target.value : toAlias(event.target.value))}
          onCompositionEnd={(event) => setAlias(toAlias(event.currentTarget.value))}
          onKeyDown={(event) => {
            if (event.key !== 'Enter' || event.nativeEvent.isComposing) return
            // Return would press the sheet's Done.
            event.preventDefault()
            submit()
          }}
          className="min-w-40 flex-1"
        />
        <Button type="button" variant="ghost" size="sm" disabled={busy} onClick={cancel}>
          Cancel
        </Button>
        <Button type="button" size="sm" disabled={busy || problem !== null} onClick={submit}>
          {verb}
        </Button>
      </div>
      <p id={noteId} aria-live="polite" className={`text-[12px] leading-snug ${alias !== '' && problem ? 'text-danger' : 'text-secondary-ink'}`}>
        {alias !== '' && problem ? problem : 'English letters, numbers and hyphens, like work or client-a.'}
      </p>
    </div>
  )
}
