/**
 * Parts of a Bot's profile that other features own: the Vault page, and this chat's model,
 * thinking and context above the rows (`ChatModelSection` on the Mac, `PhoneChatSection` on
 * iPhone). A feature registers its part once, when its module loads; the profile shows it in the
 * Mac's order: the chat's section under the Bot, then Routines, Skills, Apps, Vault and Machine.
 */
import type { LucideIcon } from 'lucide-react'
import { type ReactNode, useEffect, useMemo, useSyncExternalStore } from 'react'
import type { Contact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'

export interface ProfilePageProps {
  gateway: GatewayModel
  contact: Contact
}

/** Whether an optional page is there for a Bot; `null` until the gateway has said, which shows nothing. */
export interface PageAvailability {
  readonly available: boolean | null
  check(): Promise<void>
  subscribe(listener: () => void): () => void
}

export interface ProfilePageExtension {
  /** Its address under the profile (`/profile/<id>`), such as `vault`. */
  id: string
  title: string
  icon: LucideIcon
  /** Its row comes after this page's (`routines`, `skills`, `apps`), or last. */
  after?: string
  /** What's in it at a glance, for its row; `null` until it's known. Read it as a hook: it may subscribe. */
  useValue?: (props: ProfilePageProps) => string | null
  /** Loads what its row counts, when the profile opens. */
  load?: (props: ProfilePageProps) => void
  /** No row of its own: something else on the profile opens it, as the phone's Context row does. */
  hidden?: boolean
  /** For a page only some Bots have: what says so, or `null` for a Bot that never has it. */
  availability?: (props: ProfilePageProps) => PageAvailability | null
  render: (props: ProfilePageProps) => ReactNode
}

export interface ProfileSectionExtension {
  id: string
  /** Behind the profile's gear rather than on its first page. */
  inSettings?: boolean
  /** Under the Bot's name and description, above the page rows. `open` opens a page of the profile. */
  render: (props: ProfilePageProps & { layout: 'panel' | 'page'; open?: (page: string) => void }) => ReactNode
}

const pages: ProfilePageExtension[] = []
const sections: ProfileSectionExtension[] = []

export function registerProfilePage(page: ProfilePageExtension) {
  if (!pages.some((item) => item.id === page.id)) pages.push(page)
}

export function registerProfileSection(section: ProfileSectionExtension) {
  if (!sections.some((item) => item.id === section.id)) sections.push(section)
}

export function profilePageExtensions(): readonly ProfilePageExtension[] {
  return pages
}

/** The pages this Bot has, asking about the optional ones while the gateway is online. */
export function useProfilePages({ gateway, contact }: ProfilePageProps): readonly ProfilePageExtension[] {
  const optional = useMemo(
    () => pages.flatMap((page) => (page.availability ? [{ id: page.id, source: page.availability({ gateway, contact }) }] : [])),
    [gateway, contact]
  )
  const subscribe = useMemo(
    () => (listener: () => void) => {
      const stops = optional.map(({ source }) => source?.subscribe(listener))
      return () => stops.forEach((stop) => stop?.())
    },
    [optional]
  )
  const missing = useSyncExternalStore(subscribe, () => optional.filter(({ source }) => !source?.available).map(({ id }) => id).join(' '))
  const online = gateway.linkState.kind === 'online'
  useEffect(() => {
    if (online) for (const { source } of optional) void source?.check()
  }, [optional, online])
  return useMemo(() => {
    const hidden = missing.split(' ')
    return pages.filter((page) => !hidden.includes(page.id))
  }, [missing])
}

export function profileSectionExtensions(): readonly ProfileSectionExtension[] {
  return sections
}
