/**
 * Port of UsualUI/Settings/GatewayStatusButton.swift (`GatewayStatusButton`, `GatewayChoices`,
 * `NewsDot`, `SignOutNote`, `signOutConfirmation`).
 *
 * Which gateway, whether it's reachable, switching to the other one, naming it and signing out: the
 * sidebar's footer on a wide page, and the rail's last button, whose menu holds the sidebar actions. The phone
 * has the same in Settings, behind the gear.
 */
import type { GatewaySummary } from '@shared/api'
import { Check, Layers, LayoutGrid, ListFilter, LogOut, Pencil, Plus, QrCode, RefreshCw, Search, Settings } from 'lucide-react'
import { useLayoutEffect, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import { DropdownMenuEntries } from '@/components/menu'
import { Button } from '@/components/ui/button'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle
} from '@/components/ui/alert-dialog'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Input } from '@/components/ui/input'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { displayAddress } from '@/gateway/errors'
import { type LinkState, linkStatusText } from '@/gateway/linkStatus'
import { ConnectPhoneDialog } from '@/features/connectPhone/ConnectPhone'
import { withShortcut } from '@/features/shell/keyboard'
import { useShellNavigation } from '@/features/shell/navigation'
import { useShell } from '@/features/shell/ShellContext'
import type { UpdateWatch } from '@/features/shell/updates'
import { useMoreMenu } from '@/features/sidebar/AppsMenu'
import { filterEntries } from '@/features/sidebar/SidebarFilter'
import { useModel } from '@/model/observable'
import { useUnreadOnly } from '@/model/sidebar/unread'
import type { AppModel } from '@/model/AppModel'
import { atPublicAddress } from '@/model/browserSession'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'

export function gatewayName(gateway: Pick<GatewaySummary, 'name' | 'address'>): string {
  return gateway.name || displayAddress(gateway.address)
}

/** Green online, amber connecting, red offline. */
export function linkDotClass(state: LinkState): string {
  return state.kind === 'online' ? 'bg-online' : state.kind === 'connecting' ? 'bg-needs-you-ink' : 'bg-danger'
}

/** Another gateway has notifications waiting. */
export function NewsDot() {
  return <span aria-hidden="true" className="inline-block size-[7px] shrink-0 rounded-full bg-primary" />
}

/** What signing out does, under the button and in its confirmation. On the web it's the whole deployment's. */
const signOutNote = 'Signing out removes this gateway’s sign-in from the iolite server, for every browser that uses it, and its cached chats and drafts from this browser.'
/** The same where only this browser signs out (`BrowserSession`). The public address takes only a code from another device. */
const signOutBrowserNote =
  'Signing out ends the session only in this browser or app. The chats, drafts and files waiting to send that it kept are deleted. Your other devices stay signed in.'
export const signOutNoteFor = (app: AppModel) =>
  app.signsOutBrowser ? `${signOutBrowserNote} ${atPublicAddress() ? 'To come back, you need a new code from one of them.' : 'To come back, sign in with Hermes again.'}` : signOutNote

/** The gateway's initial on a disc, with its state on the edge. */
function GatewayDisc({ name, state, size }: { name: string; state: LinkState; size: number }) {
  return (
    <span aria-hidden="true" className="relative inline-flex shrink-0 items-center justify-center rounded-full bg-ink/10 font-semibold text-ink" style={{ width: size, height: size, fontSize: Math.round(size * 0.42) }}>
      {[...name.trim()][0]?.toUpperCase()}
      <span className={cn('absolute -right-px -bottom-px size-[10px] rounded-full border-2 border-window motion-safe:transition-colors motion-safe:duration-200', linkDotClass(state))} />
    </span>
  )
}

/** The button's padding, disc and gap: what its words can't have. */
const besideWords = 54
/** Words longer than this may end in …; with less room than this, or than they need, the disc stands alone. */
const leastWords = 52

/** Whether the footer has room for the gateway's words. Out of sight they keep their own width, to be measured. */
function useWordsFit(key: string) {
  const slot = useRef<HTMLSpanElement>(null)
  const words = useRef<HTMLSpanElement>(null)
  const [fit, setFit] = useState(true)
  useLayoutEffect(() => {
    const room = slot.current
    if (!room) return
    let previous: boolean | undefined
    const measure = () => {
      const lines = words.current
      if (!lines || !room.clientWidth) return
      const needs = Math.max(...[...lines.children].map((line) => line.scrollWidth))
      const next = room.clientWidth - besideWords >= Math.min(needs, leastWords)
      if (previous === next) return
      if (previous === undefined) setFit(next)
      else flushSync(() => setFit(next))
      previous = next
    }
    const observer = new ResizeObserver(measure)
    observer.observe(room)
    measure()
    return () => observer.disconnect()
  }, [key])
  return { slot, words, fit }
}

/**
 * The status dot, accessible name and tooltip carry the healthy state. A second line
 * draws attention only to a problem or news on another gateway.
 */
export function GatewayStatusButton({ app, gateway, railWatch, worthDoing = 0 }: { app: AppModel; gateway: GatewayModel; railWatch?: UpdateWatch; worthDoing?: number }) {
  const rail = !!railWatch
  const navigation = useShellNavigation()
  const [renaming, setRenaming] = useState(false)
  const [signingOut, setSigningOut] = useState(false)
  const [connectingPhone, setConnectingPhone] = useState(false)
  const state = gateway.linkState
  const name = gatewayName(app.activeGateway ?? gateway.summary)
  const withNews = app.gateways.filter((other) => other.id !== gateway.id && app.gatewaysWithNews.has(other.id))
  const news = withNews.length ? `New on ${gatewayName(withNews[0])}` : null
  const status = linkStatusText(state)
  const line = state.kind === 'connecting' ? 'Connecting…' : state.kind === 'offline' ? 'Offline, retrying…' : news
  const { slot, words, fit } = useWordsFit(`${rail} ${name} ${line ?? ''}`)
  const button = (
    <DropdownMenuTrigger asChild>
      <button
        type="button"
        aria-label={`Gateway ${name}, ${status}`}
        aria-description={[rail ? 'Menu with Search, New Bot or Room, Apps and Settings' : null, news, worthDoing > 0 ? 'Things worth doing in Settings' : null].filter(Boolean).join('. ') || undefined}
        className={cn(
          'ui-press relative flex cursor-pointer items-center outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 motion-safe:transition-[background-color,scale] motion-safe:duration-150',
          rail ? 'mt-1.5 size-11 justify-center rounded-full hover:bg-selection' : cn('h-11 gap-2.5 rounded-[13px] ps-1.5 text-start hover:bg-selection/60 aria-expanded:bg-selection', fit ? 'w-full min-w-0 pe-2' : 'w-[42px] shrink-0')
        )}
      >
        <GatewayDisc name={name} state={state} size={rail ? 35 : 30} />
        {!rail && (
          <span ref={words} className={cn('flex flex-col', fit ? 'min-w-0 flex-1' : 'pointer-events-none invisible absolute w-max')}>
            <span dir={textDirection(name)} className="truncate text-[13.5px] leading-[18px] font-medium text-ink">
              {name}
            </span>
            {line && <span className={cn('truncate text-[11.5px] leading-[15px]', state.kind === 'online' ? 'text-ink' : 'text-secondary-ink')}>{line}</span>}
          </span>
        )}
      </button>
    </DropdownMenuTrigger>
  )

  return (
    <>
      <DropdownMenu>
        <Tooltip>
          {rail ? <TooltipTrigger asChild>{button}</TooltipTrigger> : <span ref={slot} className="flex min-w-0 flex-1"><TooltipTrigger asChild>{button}</TooltipTrigger></span>}
          <TooltipContent side={rail ? 'right' : 'top'} className="max-w-64">
            {rail && 'Menu · '}<bdi>{name}</bdi>: {[status, news].filter(Boolean).join('. ')}
          </TooltipContent>
        </Tooltip>
        <DropdownMenuContent side={rail ? 'right' : 'top'} align={rail ? 'end' : 'start'} className="w-64 bg-floating shadow-float">
          <DropdownMenuLabel className="flex flex-col gap-0.5">
            <span dir={textDirection(name)} className="truncate">{name}</span>
            <span className="text-[12px] font-normal whitespace-normal text-secondary-ink">{status}</span>
          </DropdownMenuLabel>
          <DropdownMenuSeparator />
          <DropdownMenuItem onSelect={() => setConnectingPhone(true)}>
            <QrCode aria-hidden="true" />
            Connect Phone by QR…
          </DropdownMenuItem>
          <DropdownMenuSeparator />
          {railWatch && <RailActions gateway={gateway} watch={railWatch} worthDoing={worthDoing} />}
          <GatewayChoices app={app} onPick={(id) => navigation.openGateway(id)} />
          <DropdownMenuSeparator />
          {!app.gatewaysFixed && (
            <DropdownMenuItem onSelect={() => setRenaming(true)}>
              <Pencil aria-hidden="true" />
              Rename Gateway…
            </DropdownMenuItem>
          )}
          <DropdownMenuItem variant="destructive" onSelect={() => setSigningOut(true)}>
            <LogOut aria-hidden="true" />
            Sign Out…
          </DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>
      <ConnectPhoneDialog demo={gateway.isDemo} open={connectingPhone} onOpenChange={setConnectingPhone} />
      <RenameGatewayDialog app={app} gatewayId={gateway.id} open={renaming} onOpenChange={setRenaming} />
      <SignOutDialog app={app} gatewayId={gateway.id} name={name} open={signingOut} onOpenChange={setSigningOut} />
    </>
  )
}

function RailActions({ gateway, watch, worthDoing }: { gateway: GatewayModel; watch: UpdateWatch; worthDoing: number }) {
  const shell = useShell()
  const navigation = useShellNavigation()
  const more = useMoreMenu(gateway)
  const filtering = useUnreadOnly().on
  const stale = useModel(watch).isStale
  return (
    <>
      <DropdownMenuEntries
        entries={[
          { kind: 'item', icon: Search, label: withShortcut('Search', 'search'), onSelect: () => shell.setPalette(true) },
          { kind: 'item', icon: Plus, label: 'New Bot or Room', onSelect: shell.newBot },
          { kind: 'item', icon: LayoutGrid, label: 'Apps', onSelect: more.openApps },
          { kind: 'sub', icon: Layers, label: 'More', entries: more.entries },
          { kind: 'sub', icon: ListFilter, label: filtering ? 'Filter · Unread Only' : 'Filter', entries: filterEntries(gateway) },
          {
            kind: 'item',
            icon: Settings,
            label: withShortcut('Settings', 'settings'),
            detail: worthDoing > 0 ? `${worthDoing} ${worthDoing === 1 ? 'thing' : 'things'} worth doing` : undefined,
            onSelect: () => navigation.openSettings()
          }
        ]}
      />
      {stale && (
        <DropdownMenuItem onSelect={() => window.location.reload()}>
          <RefreshCw aria-hidden="true" />
          Reload to use the new version
        </DropdownMenuItem>
      )}
      <DropdownMenuSeparator />
    </>
  )
}

/** Each gateway, a check on the one in use: choosing another switches to it. Then Add Gateway, until there are as many as the app takes; none where they can't be changed (`gatewaysFixed`). */
export function GatewayChoices({ app, onPick }: { app: AppModel; onPick: (gatewayId: string) => void }) {
  const activeId = app.active?.id
  return (
    <>
      <DropdownMenuLabel className="text-[12px] font-normal text-secondary-ink">Gateways</DropdownMenuLabel>
      {app.gateways.map((summary) => (
        <DropdownMenuItem
          key={summary.id}
          onSelect={() => (summary.signedIn ? onPick(summary.id) : app.addGateway())}
          disabled={!summary.signedIn && !app.canAddGateway}
        >
          {summary.id === activeId ? <Check aria-hidden="true" /> : <span className="size-4" aria-hidden="true" />}
          <span className="flex min-w-0 flex-col">
            <span dir={textDirection(gatewayName(summary))} className="truncate">{gatewayName(summary)}</span>
            {!summary.signedIn ? (
              <span className="text-[12px] text-secondary-ink">{app.gatewaysFixed ? 'Signed out' : 'Signed out. Choose it to sign in again.'}</span>
            ) : app.gatewaysWithNews.has(summary.id) ? (
              <span className="text-[12px] text-secondary-ink">New notifications</span>
            ) : null}
          </span>
        </DropdownMenuItem>
      ))}
      {!app.gatewaysFixed && (
        <DropdownMenuItem disabled={!app.canAddGateway} onSelect={() => app.addGateway()}>
          <Plus aria-hidden="true" />
          Add Gateway…
        </DropdownMenuItem>
      )}
      {app.isFull && (
        <DropdownMenuLabel className="text-[12px] font-normal whitespace-normal text-secondary-ink">iolite connects to two gateways at most.</DropdownMenuLabel>
      )}
      {app.isDemo && <DropdownMenuLabel className="text-[12px] font-normal whitespace-normal text-secondary-ink">The demo’s gateways are made up.</DropdownMenuLabel>}
    </>
  )
}

/** A name of your own for a gateway, kept on the server with it. Empty goes back to its address. */
export function RenameGatewayDialog({ app, gatewayId, open, onOpenChange }: { app: AppModel; gatewayId: string; open: boolean; onOpenChange: (open: boolean) => void }) {
  const summary = app.gateways.find((gateway) => gateway.id === gatewayId)
  const [name, setName] = useState('')
  const host = summary ? displayAddress(summary.address) : ''
  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (next) setName(summary?.name ?? '')
        onOpenChange(next)
      }}
    >
      <DialogContent className="bg-floating shadow-float sm:max-w-sm" onOpenAutoFocus={() => setName(summary?.name ?? '')}>
        <form
          className="grid gap-4"
          onSubmit={(event) => {
            event.preventDefault()
            // Our server keeps the old name for an empty one, so empty sends the address's.
            void app.rename(gatewayId, name.trim() || new URL(summary?.address ?? 'http://localhost').hostname)
            onOpenChange(false)
          }}
        >
          <DialogHeader>
            <DialogTitle>Rename Gateway</DialogTitle>
            <DialogDescription>Every browser that uses this iolite server sees the name. Leave it empty to use the address.</DialogDescription>
          </DialogHeader>
          <Input aria-label="Gateway name" autoFocus placeholder={host} value={name} dir={textDirection(name)} onChange={(event) => setName(event.target.value)} />
          <DialogFooter>
            <Button type="button" variant="secondary" onClick={() => onOpenChange(false)}>
              Cancel
            </Button>
            <Button type="submit">Rename</Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

/** Asks before signing out: it can't be undone, and the chats come back only from the gateway. */
export function SignOutDialog({ app, gatewayId, name, open, onOpenChange }: { app: AppModel; gatewayId: string; name: string; open: boolean; onOpenChange: (open: boolean) => void }) {
  const asking = useModel(app).signingOut !== null
  return (
    <AlertDialog open={open} onOpenChange={onOpenChange}>
      <AlertDialogContent className="bg-floating shadow-float">
        <AlertDialogHeader>
          <AlertDialogTitle>{app.signsOutBrowser ? 'Sign out of iolite here?' : `Sign out of ${name}?`}</AlertDialogTitle>
          <AlertDialogDescription>{signOutNoteFor(app)}</AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel disabled={asking}>Cancel</AlertDialogCancel>
          <AlertDialogAction
            className="bg-danger-fill text-on-color hover:bg-danger-fill/90"
            disabled={asking}
            onClick={(event) => {
              const leaving = app.signOut(gatewayId)
              if (!app.signsOutBrowser) return
              // The server answers first. If it can't, this closes and the page says so.
              event.preventDefault()
              void leaving.then(() => onOpenChange(false))
            }}
          >
            {asking ? 'Signing Out…' : 'Sign Out'}
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  )
}
