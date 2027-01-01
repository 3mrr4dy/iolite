/** One account of a hosted app: whether it works, and signing in again, renaming and disconnecting it alone. */
import { LoaderCircle } from 'lucide-react'
import { useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { AliasField } from '@/features/apps/AliasField'
import { SignInProgress } from '@/features/apps/ConnectorConnect'
import type { Connecting, ConnectorAccount } from '@/model/apps/ConnectorList'

function statusWords(account: ConnectorAccount): string {
  if (account.active) return 'Connected'
  if (account.status === 'pending') return 'Sign-in not finished'
  const words = account.status.replace(/[-_]+/g, ' ').trim().toLowerCase()
  return words ? words.charAt(0).toUpperCase() + words.slice(1) : 'Not connected'
}

export function AccountRow({ account, name, others, attempt, busy, disabled, rename, signIn, stop, disconnect }: {
  account: ConnectorAccount
  name: string
  others: readonly ConnectorAccount[]
  /** Its own sign-in, when one is under way or failed. */
  attempt?: Connecting
  busy: boolean
  disabled: boolean
  rename: (alias: string) => Promise<boolean>
  signIn: () => void
  /** Ends a sign-in under way, or clears a failed one. */
  stop: () => void
  disconnect: () => void
}) {
  const [editing, setEditing] = useState(false)
  const [saving, setSaving] = useState(false)
  const renameButton = useRef<HTMLButtonElement>(null)
  const signingIn = attempt !== undefined && attempt.kind !== 'failed'

  const close = () => {
    setEditing(false)
    // The button is back only once this has drawn.
    setTimeout(() => renameButton.current?.focus(), 0)
  }
  const save = async (alias: string) => {
    if (alias === account.alias) return close()
    setSaving(true)
    const saved = await rename(alias).finally(() => setSaving(false))
    if (saved) close()
  }

  if (editing) {
    return (
      <li className="px-3.5 py-2.5">
        <AliasField label={`Name for ${name}`} start={account.alias} verb={saving ? 'Saving…' : 'Save'} busy={saving} others={others} save={(alias) => void save(alias)} cancel={close} />
      </li>
    )
  }
  return (
    <li className="flex flex-col gap-2 px-3.5 py-2.5">
      <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
        <span className="flex min-w-40 flex-1 flex-col gap-0.5">
          <span dir="auto" className="text-start text-[14px] [overflow-wrap:anywhere] text-ink">
            {name}
          </span>
          <span className="text-[12.5px] [overflow-wrap:anywhere] text-secondary-ink">
            {account.alias && account.label && account.label !== account.alias && <span dir="auto">{account.label} · </span>}
            <span className={account.active ? undefined : 'text-danger'}>{statusWords(account)}</span>
          </span>
          {account.statusReason && (
            <span dir="auto" className="text-start text-[12.5px] [overflow-wrap:anywhere] text-danger">
              {account.statusReason}
            </span>
          )}
        </span>
        {busy ? (
          <LoaderCircle className="size-4 animate-spin text-secondary-ink" role="status" aria-label={`Disconnecting ${name}`} />
        ) : (
          !signingIn && (
            <span className="flex flex-wrap gap-1.5">
              <Button type="button" variant={account.active ? 'ghost' : 'default'} size="xs" disabled={disabled} aria-label={account.active ? `Change the sign-in of ${name}` : `Sign in again to ${name}`} onClick={signIn}>
                {account.active ? 'Change Sign-In' : 'Sign In Again'}
              </Button>
              <Button ref={renameButton} type="button" variant="ghost" size="xs" disabled={disabled} aria-label={`Rename ${name}`} onClick={() => setEditing(true)}>
                {account.alias ? 'Rename' : 'Name'}
              </Button>
              <Button type="button" variant="outline" size="xs" disabled={disabled} aria-label={`Disconnect ${name}`} onClick={disconnect}>
                Disconnect
              </Button>
            </span>
          )
        )}
      </div>
      {attempt && <SignInProgress attempt={attempt} name={name} stop={stop} />}
    </li>
  )
}
