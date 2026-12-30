/**
 * Port of UsualUI/Avatar/AgentAvatar.swift and AvatarArt.swift.
 *
 * A Bot's avatar: the picture it was given in the official app, or else its glyph, a free-standing
 * shape in its colour with two eyes (`BotGlyph`). The main Bot, Hermes, uses Io unless customised. A working
 * Bot wears a green dot with a ring growing out of it, one that needs you an amber dot. Sizes are in
 * CSS pixels; the browser's zoom grows them.
 */
import type { CSSProperties } from 'react'
import { MessageSquare } from 'lucide-react'
import { IoStone, type IoState } from '@/components/avatar/IoStone'
import { useIoPresence, usesIo } from '@/components/avatar/ioPresence'
import { BotGlyph } from '@/components/avatar/BotGlyph'
import { useApp, useActiveGateway } from '@/model/react'
import { quietLink } from '@/gateway/linkStatus'
import { useModel } from '@/model/observable'
import { type Activity, type Contact, isMainBot } from '@/model/contact'
import { cn } from '@/lib/utils'
import './avatar.css'

// The characters are plain PNGs in UsualUI's resources, shared with the Apple apps. Only their
// addresses are bundled; each loads when a starter Bot's picture is drawn from it.
const art: Record<string, string> = Object.fromEntries(
  Object.entries(import.meta.glob<string>('@artwork/Avatars/avatar-*.png', { eager: true, query: '?url', import: 'default' })).flatMap(
    ([path, url]) => {
      const slug = /avatar-([a-z]+)\.png$/.exec(path)?.[1]
      return slug ? [[slug, url]] : []
    }
  )
)

/** The character image for a slug, if it's bundled. */
export function avatarArt(character: string): string | undefined {
  return art[character]
}

/** A Bot's own picture on the gateway in use, as a data URL, or `null` to draw its glyph. */
export function useBotPicture(contactId: string): string | null {
  const app = useApp()
  const pictures = useModel(app.active?.pictures ?? null)
  return pictures?.url(contactId) ?? null
}

export function AgentAvatar({
  contact,
  size = 44,
  showsStatus = true,
  picture,
  ioState,
  cutOut = false,
  className
}: {
  contact: Pick<Contact, 'id' | 'tint' | 'shape' | 'activity' | 'kind' | 'details' | 'picture'>
  size?: number
  /** Off where a badge has the corner, or the row around it already says the Bot is at work. */
  showsStatus?: boolean
  /** The Bot's own picture; left out, it's read from the gateway in use. */
  picture?: string | null
  ioState?: IoState
  /** Parts it from the avatar under it, with an edge in the window's colour. */
  cutOut?: boolean
  className?: string
}) {
  const own = useBotPicture(contact.id)
  const shown = picture === undefined ? own : picture
  const io = !shown && usesIo(contact)
  const state = ioState ?? (contact.activity === 'working' ? 'working' : contact.activity === 'needsYou' ? 'needs-approval' : 'ready')
  return (
    <span className={cn('relative inline-block shrink-0', className)} style={{ width: size, height: size }} aria-hidden="true">
      {contact.id.startsWith('session:') ? (
        <MessageSquare className="size-full p-[12%] text-secondary-ink" strokeWidth={1.6} />
      ) : shown ? (
        <>
          {cutOut && <span className="absolute -inset-[2px] rounded-full bg-window" />}
          <span className="bot-picture absolute inset-0 overflow-hidden rounded-full bg-pane">
            <img src={shown} alt="" draggable={false} className="size-full object-cover" />
          </span>
        </>
      ) : io ? (
        <IoStone state={state} cutOut={cutOut} className="size-full" />
      ) : (
        <BotGlyph id={contact.id} tint={contact.tint} shape={contact.shape} main={isMainBot(contact as Contact)} working={contact.activity === 'working'} cutOut={cutOut} size={size} />
      )}
      {showsStatus && (io && (state === 'failed' || state === 'stopped' || state === 'disconnected')
        ? <span className={cn('absolute end-0 bottom-0 size-[28%] rounded-full border-[1.5px] border-window', state === 'failed' ? 'bg-danger' : 'bg-secondary-ink')} />
        : <StatusDot activity={contact.activity} avatar={size} pulse={!io} />)}
    </span>
  )
}

/**
 * Green while a Bot works, amber while it needs you, on its avatar's rim at the bottom right. One
 * dot, as a Bot is only ever one of these.
 */
export function StatusDot({ activity, avatar, pulse = true }: { activity: Activity; avatar: number; pulse?: boolean }) {
  if (activity === 'idle') return null
  const diameter = Math.max(8, Math.round(avatar * 0.27))
  // On the circle's edge, which is this far in from the avatar's corner.
  const inward = avatar * 0.146 - diameter / 2
  const fill = activity === 'working' ? 'bg-online' : 'bg-needs-you-ink'
  const style: CSSProperties = { width: diameter, height: diameter, right: inward, bottom: inward, borderWidth: avatar < 30 ? 1.5 : 2 }
  return (
    <span className="absolute rounded-full border-window" style={style}>
      {pulse && activity === 'working' && <span className={cn('working-pulse', fill)} />}
      <span className={cn('absolute inset-0 rounded-full', fill)} />
    </span>
  )
}

/**
 * A room's avatar: two member avatars overlapping on a diagonal, with the room's dot on the front
 * one. The members never show a working ring: none of them is the one at work.
 */
export function RoomAvatar({ members, size = 44, activity = 'idle' }: { members: Contact[]; size?: number; activity?: Activity }) {
  const memberSize = size * 0.68
  const offset = size - memberSize
  const [first, second] = members
  return (
    <span className="relative inline-block shrink-0" style={{ width: size, height: size }} aria-hidden="true">
      {first && (
        <span className="absolute top-0 left-0">
          <AgentAvatar contact={{ ...first, activity: 'idle' }} size={memberSize} />
          {!second && <StatusDot activity={activity} avatar={memberSize} />}
        </span>
      )}
      {second && (
        <span className="absolute" style={{ left: offset, top: offset }}>
          <AgentAvatar contact={{ ...second, activity: 'idle' }} size={memberSize} cutOut />
          <StatusDot activity={activity} avatar={memberSize} />
        </span>
      )}
      {!first && <span className="absolute inset-0 rounded-full bg-bubble" />}
    </span>
  )
}

/** A Bot's or a room's picture; `members` are the room's Bots. */
export function ContactAvatar({
  contact,
  members,
  size,
  live = false,
  ioState,
  showsStatus = true
}: {
  contact: Contact
  members: Contact[]
  size: number
  /** Sidebar only. Static lists and historical rooms do not subscribe to live turns. */
  live?: boolean
  ioState?: IoState
  showsStatus?: boolean
}) {
  if (live && usesIo(contact)) return <LiveIo contact={contact} size={size} showsStatus={showsStatus} />
  return contact.kind === 'room' ? (
    <RoomAvatar members={members} size={size} activity={showsStatus ? contact.activity : 'idle'} />
  ) : (
    <AgentAvatar contact={contact} size={size} showsStatus={showsStatus} ioState={ioState} />
  )
}

/** One subscription for the primary sidebar identity, never one per message or Bot. */
function LiveIo({ contact, size, showsStatus }: { contact: Contact; size: number; showsStatus: boolean }) {
  const gateway = useActiveGateway()
  const thread = useModel(gateway?.existingThread(contact.id) ?? null)
  const ioState = useIoPresence(thread, contact.activity, gateway?.linkState ?? quietLink)
  return <AgentAvatar contact={contact} size={size} showsStatus={showsStatus} ioState={ioState} />
}
