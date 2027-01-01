/** A hosted app's accounts, in its sheet: adding another, and changing or removing each on its own, never all at once. */
import { Plus } from 'lucide-react'
import { useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { AccountRow } from '@/features/apps/AccountRow'
import { AliasField } from '@/features/apps/AliasField'
import { accountCount, ConnectButton, signInPage, SignInProgress } from '@/features/apps/ConnectorConnect'
import { SheetSection } from '@/features/profile/SheetForm'
import { Confirm } from '@/features/settings/gateway/Confirm'
import type { Connector, ConnectorAccount, ConnectorList } from '@/model/apps/ConnectorList'

type Question = { kind: 'disconnect' | 'change'; account: ConnectorAccount; name: string }

export function ConnectorAccounts({ list, connector, agentName }: { list: ConnectorList; connector: Connector; agentName: string }) {
  const accounts = connector.accounts ?? []
  const [asked, setAsked] = useState<Question | null>(null)
  const [asks, setAsks] = useState(false)
  const [removing, setRemoving] = useState<string | null>(null)
  const nameOf = (account: ConnectorAccount) => account.alias || account.label || (accounts.length > 1 ? `Account ${accounts.indexOf(account) + 1}` : `${connector.name} account`)
  const attempts = list.attemptsOf(connector.slug)
  const first = attempts.find(({ target }) => target.kind === 'first')?.state
  const unlisted = accounts.length === 0 && (connector.isConnected || accountCount(connector) > 0)
  const ask = (kind: Question['kind'], account: ConnectorAccount) => {
    setAsked({ kind, account, name: nameOf(account) })
    setAsks(true)
  }
  const signIn = (account: ConnectorAccount) => void list.reconnectAccount(connector, account.id, signInPage(list))
  const rest = accounts.length > 1 ? ` Your other ${connector.name} accounts stay as they are.` : ''

  return (
    <SheetSection
      title={accounts.length > 1 ? `Accounts · ${accounts.length}` : 'Account'}
      footer={
        accounts.length > 0 && (
          <div className="flex flex-col gap-1.5">
            <Choosing accounts={accounts} nameOf={nameOf} agentName={agentName} />
            <p>Accounts belong to your Nous Portal. Disconnecting one takes it from every Bot that uses it.</p>
          </div>
        )
      }
    >
      {accounts.length > 0 && (
        <ul className="flex flex-col divide-y divide-border rounded-xl border border-border bg-surface">
          {accounts.map((account) => (
            <AccountRow
              key={account.id}
              account={account}
              name={nameOf(account)}
              others={accounts.filter((other) => other.id !== account.id)}
              attempt={attempts.find(({ target }) => target.kind === 'again' && target.id === account.id)?.state}
              busy={removing === account.id}
              disabled={removing !== null || list.disconnecting.has(connector.slug)}
              rename={(alias) => list.renameAccount(connector, account.id, alias)}
              // Replacing a sign-in that works is worth a question; mending a broken one isn't.
              signIn={() => (account.active ? ask('change', account) : signIn(account))}
              stop={() => void list.cancelConnecting(connector, { kind: 'again', id: account.id })}
              disconnect={() => ask('disconnect', account)}
            />
          ))}
        </ul>
      )}
      {accounts.length > 0 && <AddAnother list={list} connector={connector} accounts={accounts} />}
      {unlisted && (
        <div className="flex flex-col items-start gap-2 text-[13px] text-secondary-ink">
          <p>Hermes didn’t list its accounts, so they can’t be added to or changed one by one here.</p>
          <Button type="button" variant="outline" size="sm" onClick={() => void list.refresh()}>
            Check Again
          </Button>
        </div>
      )}
      {(first || (accounts.length === 0 && !unlisted)) && (
        <div className="flex min-h-9 flex-wrap items-center gap-x-3 gap-y-2">
          <ConnectButton connector={connector} list={list} size="sm" />
          {first?.kind === 'waiting' && <span className="min-w-0 flex-1 text-[12.5px] leading-snug text-secondary-ink">Finish on the page that opened. If it’s closed or never opened, stop and try again.</span>}
          {first?.kind === 'failed' && (
            <Button type="button" variant="ghost" size="sm" onClick={() => void list.cancelConnecting(connector)}>
              Dismiss
            </Button>
          )}
          {!first && <span className="min-w-0 flex-1 text-[12.5px] leading-snug text-secondary-ink">Opens {connector.name}’s sign-in page. {agentName} can use it once you finish.</span>}
        </div>
      )}
      {asked && (
        <Confirm
          open={asks}
          onOpenChange={setAsks}
          title={asked.kind === 'change' ? `Change the sign-in of ${asked.name}?` : `Disconnect ${asked.name}?`}
          message={
            asked.kind === 'change'
              ? `It works now. Once you finish on ${connector.name}’s page, the account you choose there takes its place for every Bot that uses it.${rest} To keep both, add another account instead.`
              : `This account is removed from your Nous Portal, so every Bot that uses it loses it.${rest}`
          }
          verb={asked.kind === 'change' ? 'Change Sign-In' : 'Disconnect'}
          onConfirm={async () => {
            if (asked.kind === 'change') return signIn(asked.account)
            setRemoving(asked.account.id)
            try {
              await list.disconnectAccount(connector, asked.account.id)
            } finally {
              setRemoving(null)
            }
          }}
        />
      )}
    </SheetSection>
  )
}

/** With several accounts, how the Bot is told which to use. Hermes has no setting for it. */
function Choosing({ accounts, nameOf, agentName }: { accounts: ConnectorAccount[]; nameOf: (account: ConnectorAccount) => string; agentName: string }) {
  const working = accounts.filter((account) => account.active)
  if (working.length < 2) return null
  const named = working.find((account) => account.alias)
  const newest = working.find((account) => account.isNewest)
  const unnamed = working.some((account) => !account.alias)
  return (
    <p>
      Tell {agentName} which account to use by its name{named && <>, like “use <bdi>{named.alias}</bdi>”</>}. If you don’t, Hermes may use the newest one{newest && <> (<bdi>{nameOf(newest)}</bdi>)</>}.
      {unnamed && ' Give each account a name first, so it can be told apart.'}
    </p>
  )
}

function AddAnother({ list, connector, accounts }: { list: ConnectorList; connector: Connector; accounts: ConnectorAccount[] }) {
  const [naming, setNaming] = useState(false)
  const button = useRef<HTMLButtonElement>(null)
  const added = list.attemptsOf(connector.slug).flatMap(({ target, state }) => (target.kind === 'add' ? [{ target, state }] : []))[0]
  if (connector.multipleAccounts === false) return <p className="text-[12.5px] leading-snug text-secondary-ink">{connector.name} takes one account here.</p>
  if (added && added.state.kind !== 'failed') {
    return (
      <div className="flex flex-col gap-1.5 rounded-xl border border-border bg-surface px-3.5 py-2.5">
        <p className="text-[14px] text-ink">
          Adding <bdi>{added.target.alias}</bdi>
        </p>
        <SignInProgress attempt={added.state} name={added.target.alias} stop={() => void list.cancelConnecting(connector, added.target)} />
      </div>
    )
  }
  const failure = added && <SignInProgress attempt={added.state} name={added.target.alias} stop={() => void list.cancelConnecting(connector, added.target)} />
  if (!naming) {
    return (
      <div className="flex flex-col items-start gap-2">
        {failure}
        <Button ref={button} type="button" variant="outline" size="sm" onClick={() => setNaming(true)}>
          <Plus aria-hidden="true" />
          Add Another Account…
        </Button>
      </div>
    )
  }
  return (
    <div className="flex flex-col gap-2 rounded-xl border border-border bg-surface px-3.5 py-3">
      {failure}
      <p className="text-[13px] leading-snug text-secondary-ink">
        Name the new account, then sign in on {connector.name}’s page. If the page is already signed in to another account, switch there first. {accounts.length > 1 ? 'The accounts you have stay as they are.' : 'The account you have stays as it is.'}
      </p>
      <AliasField
        label={`Name for the new ${connector.name} account`}
        start={added?.target.alias}
        verb="Sign In"
        others={accounts}
        save={(alias) => {
          setNaming(false)
          void list.addAccount(connector, alias, signInPage(list))
        }}
        cancel={() => {
          setNaming(false)
          setTimeout(() => button.current?.focus(), 0)
        }}
      />
    </div>
  )
}
