/** Connecting a hosted app, shared by its row and its sheet: what's going on, and the button for it. */
import { LoaderCircle } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { openSignInPage } from '@/features/apps/signInPage'
import type { Connecting, Connector, ConnectorList } from '@/model/apps/ConnectorList'
import { firstAccount, type SignInTarget } from '@/model/apps/connectorSignIn'

/** How many accounts it has, by whichever list Hermes gave more in. More than one, and they're only ever removed one by one. */
export function accountCount(connector: Connector): number {
  return Math.max(connector.accounts?.length ?? 0, connector.accountIds.length)
}

/** Accounts that stopped working: their sign-in ran out, or the vendor ended it. One never finished isn't among them. */
export function lapsedAccounts(connector: Connector): number {
  return connector.accounts?.filter((account) => !account.active && account.status !== 'pending').length ?? 0
}

/** Has an account, working or not. One being signed in to for the first time isn't there yet. */
export function hasAccount(connector: Connector): boolean {
  if (connector.isConnected || (connector.statusReason !== undefined && connector.accountIds.length > 0)) return true
  return connector.accounts?.some((account) => account.status !== 'pending') ?? false
}

/** What one button can sign in to: a new app, or its only account. `null` with several: that's a choice for its sheet. */
export function oneSignIn(connector: Connector): SignInTarget | null {
  if (accountCount(connector) > 1) return null
  const [account] = connector.accounts ?? []
  return account ? { kind: 'again', id: account.id } : firstAccount
}

/** The app's words for a search, its accounts' names among them. */
export function accountWords(connector: Connector): string {
  return (connector.accounts ?? []).flatMap((account) => [account.alias, account.label]).join(' ')
}

/** How many accounts work now, over all the apps: one app can have several. */
export function activeAccounts(connectors: readonly Connector[]): number {
  // A connected app whose accounts Hermes doesn't list has at least the one.
  return connectors.reduce((sum, { accounts, isConnected }) => sum + (accounts?.length ? accounts.filter((account) => account.active).length : isConnected ? 1 : 0), 0)
}

const underWay = {
  starting: 'Getting the sign-in page…',
  waiting: 'Waiting for you to finish signing in…',
  checking: 'Checking the account…'
}

/** `own` leaves out sign-ins to one of its accounts, for its sheet, which shows each beside its account. */
export function connectorStatus(list: ConnectorList, connector: Connector, own = false): { words: string | undefined; isProblem: boolean } {
  const attempts = list.attemptsOf(connector.slug).filter(({ target }) => !own || target.kind === 'first')
  const state = (attempts.find((attempt) => attempt.state.kind !== 'failed') ?? attempts[0])?.state
  if (state) return state.kind === 'failed' ? { words: state.message, isProblem: true } : { words: underWay[state.kind], isProblem: false }
  if (connector.isConnected) {
    const count = accountCount(connector)
    const lapsed = lapsedAccounts(connector)
    if (lapsed > 0) return { words: count === 1 ? 'Needs signing in again' : `${lapsed} of ${count} accounts ${lapsed === 1 ? 'needs' : 'need'} signing in again`, isProblem: true }
    const working = activeAccounts([connector])
    return { words: working > 1 ? `Connected · ${working} accounts` : 'Connected', isProblem: false }
  }
  if (lapsedAccounts(connector) > 0 && hasAccount(connector)) {
    return { words: connector.statusReason ?? (accountCount(connector) === 1 ? 'Needs signing in again' : 'All its accounts need signing in again'), isProblem: true }
  }
  return { words: connector.statusReason ?? connector.summary, isProblem: connector.statusReason !== undefined }
}

const touch = 'pointer-coarse:h-9 pointer-coarse:px-3'

/**
 * Connect, Stop while the vendor's page is open, or a spinner while it's on its way. An app with an
 * account signs in to that account, by its ID.
 */
export function ConnectButton({ connector, list, title = 'Connect', size = 'xs', variant = 'default' }: { connector: Connector; list: ConnectorList; title?: string; size?: 'xs' | 'sm'; variant?: 'default' | 'secondary' }) {
  const active = list.attemptsOf(connector.slug).find(({ state }) => state.kind !== 'failed')
  const target = oneSignIn(connector)
  if (active?.state.kind === 'starting' || active?.state.kind === 'checking') {
    return <LoaderCircle className="size-4 shrink-0 animate-spin text-secondary-ink" role="status" aria-label={`Connecting ${connector.name}`} />
  }
  if (active) {
    return (
      <Button type="button" variant="outline" size={size} className={touch} onClick={() => void list.cancelConnecting(connector, active.target)} aria-label={`Stop connecting ${connector.name}`}>
        Stop
      </Button>
    )
  }
  if (!target) return null
  return (
    <Button
      type="button"
      variant={variant}
      size={size}
      className={touch}
      aria-label={`${title} ${connector.name}`}
      onClick={() => void list.signIn(connector, target, signInPage(list))}
    >
      {title}
    </Button>
  )
}

/** Call it in the click itself: a browser blocks a tab opened later. The demo opens no page. */
export const signInPage = (list: ConnectorList) => (list.isDemo ? () => undefined : openSignInPage())

/** Where one account's sign-in is, with Stop, or why it didn't finish. */
export function SignInProgress({ attempt, name, stop }: { attempt: Connecting; name: string; stop: () => void }) {
  const failed = attempt.kind === 'failed'
  return (
    <div className="flex flex-wrap items-center gap-x-3 gap-y-2 text-[12.5px] leading-snug">
      <span role={failed ? 'alert' : 'status'} className={`flex min-w-40 flex-1 items-center gap-2 [overflow-wrap:anywhere] ${failed ? 'text-danger' : 'text-secondary-ink'}`}>
        {(attempt.kind === 'starting' || attempt.kind === 'checking') && <LoaderCircle className="size-3.5 shrink-0 animate-spin" aria-hidden="true" />}
        {failed ? attempt.message : attempt.kind === 'waiting' ? 'Finish on the page that opened. If it’s closed or never opened, stop and try again.' : underWay[attempt.kind]}
      </span>
      {(failed || attempt.kind === 'waiting') && (
        <Button type="button" variant={failed ? 'ghost' : 'outline'} size="xs" className={touch} aria-label={failed ? `Dismiss the problem with ${name}` : `Stop signing in to ${name}`} onClick={stop}>
          {failed ? 'Dismiss' : 'Stop'}
        </Button>
      )}
    </div>
  )
}
