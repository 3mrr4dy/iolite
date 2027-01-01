/**
 * Which account of an app a sign-in is for, and the names accounts go by. Hermes takes a new `alias`
 * as another account and a `connection_id` as one to sign in to again; without either it means the
 * app's first account, and answers "connected" when that one already works.
 */
import { describeConnectorError } from '@/model/apps/connectionTarget'
import type { ConnectorAccount } from '@/model/apps/connectorInventory'
import { jsonRpcErrorReason } from '@vendor/hermes/json-rpc-channel'

export type SignInTarget = { kind: 'first' } | { kind: 'add'; alias: string } | { kind: 'again'; id: string }

export const firstAccount: SignInTarget = { kind: 'first' }

/** Where a sign-in is kept among the ones under way: two accounts of one app never share one. */
export function signInKey(slug: string, target: SignInTarget): string {
  if (target.kind === 'first') return slug
  return target.kind === 'add' ? `${slug}+${target.alias}` : `${slug}#${target.id}`
}

/** The target a key of `slug` stands for; `null` when the key belongs to another app. */
export function signInTargetOf(slug: string, key: string): SignInTarget | null {
  if (key === slug) return firstAccount
  if (key.startsWith(`${slug}+`)) return { kind: 'add', alias: key.slice(slug.length + 1) }
  return key.startsWith(`${slug}#`) ? { kind: 'again', id: key.slice(slug.length + 1) } : null
}

export function connectParams(slug: string, target: SignInTarget) {
  const connectors = [slug]
  if (target.kind === 'add') return { connectors, alias: target.alias }
  // An alias beside the ID is refused, and `reconnect` alone looks at every account of the app.
  return target.kind === 'again' ? { connectors, reconnect: true, connection_id: target.id } : { connectors }
}

const maxAliasLength = 32

/** What's typed, closer to a name Hermes takes: lowercase, with hyphens for spaces. */
export const toAlias = (text: string) => text.toLowerCase().replace(/[\s_]+/g, '-')

/** Why Hermes would refuse `alias` for an account among `others`, or `null` when it takes it. */
export function aliasProblem(alias: string, others: readonly ConnectorAccount[] = []): string | null {
  if (alias === '') return 'Give the account a name.'
  if (alias.length > maxAliasLength) return `Use at most ${maxAliasLength} characters.`
  if (!/^[a-z0-9][a-z0-9-]*$/.test(alias)) return 'Use English letters, numbers and hyphens, starting with a letter or number.'
  // Hermes finds an account without a name by its label, so that one counts as taken too.
  if (others.some((account) => (account.alias || account.label).toLowerCase() === alias)) return `Another account is already called “${alias}”.`
  return null
}

/**
 * The account a finished sign-in left, going by what Hermes lists now, or `null` when it isn't there.
 * `before` is what it listed before the sign-in: an account that already worked proves nothing.
 * `connectionId` is the account Hermes last said the sign-in is for, and `connected` whether it also
 * said that one finished.
 */
export function signedInAccount(
  target: SignInTarget, accounts: readonly ConnectorAccount[], before: readonly ConnectorAccount[], connectionId?: string, connected = true
): ConnectorAccount | null {
  const works = accounts.filter((account) => account.active)
  if (target.kind === 'first') return works[0] ?? null
  const isNew = (account: ConnectorAccount) => !before.some((old) => old.id === account.id)
  // One under the right name is still another sign-in's when Hermes named a different account.
  const fits = (account: ConnectorAccount) => !connectionId || account.id === connectionId
  if (target.kind === 'add') return works.find((account) => account.alias === target.alias && isNew(account) && fits(account)) ?? null
  const old = before.find((account) => account.id === target.id)
  if (!old) return null
  return works.find((account) => {
    if (!fits(account)) return false
    if (account.id === target.id) return !old.active || (connected && connectionId === target.id)
    // One in its place keeps its name. Without a name, only Hermes's word tells it from any other new account.
    return isNew(account) && account.alias === old.alias && (old.alias !== '' || connectionId !== undefined)
  }) ?? null
}

/** Hermes's refusals about one account, in words; the rest as for any connector error. */
export function describeAccountError(error: unknown): string {
  switch (jsonRpcErrorReason(error)) {
    case 'ALIAS_TAKEN':
      return 'Another account already has that name. Choose a different one.'
    case 'CONNECTION_NOT_FOUND':
      return 'Hermes no longer has that account. Refresh the accounts.'
    case 'LINK_STILL_VALID':
      return 'A sign-in page for this account is still open. Finish there, or wait a few minutes and try again.'
    case 'ORG_REQUIRED':
      return 'Choose an organization in your Nous Portal first, then try again.'
    case 'INVALID_PARAMS':
      return 'This version of Hermes can’t do that for a single account. Nothing was changed.'
    default:
      return describeConnectorError(error)
  }
}
