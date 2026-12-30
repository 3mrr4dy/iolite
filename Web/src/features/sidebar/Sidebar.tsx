/**
 * Port of the Mac's sidebar in UsualUI/RootView.swift (`ContactsSplitView.sidebar`,
 * `sidebarFooter`, `sidebarToolbar`, `resizeEdge`, `newButton`, `pluginsButton`).
 *
 * The chats on the left of a wide page: Sidebar toggle, Search, Filter and New at the top; the list; then
 * the update notes, the gateway in use, Apps and Settings at the foot. Drag its edge to resize it;
 * narrower than a list fits, it's the rail of avatars, with actions in the gateway menu.
 */
import { ListFilter, PanelLeft, Plus, Search, Settings } from 'lucide-react'
import { useLayoutEffect, useRef } from 'react'
import { IconButton } from '@/components/IconButton'
import { Button } from '@/components/ui/button'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { emptyListText, offersTryAgain } from '@/gateway/linkStatus'
import { ModeSwitch } from '@/features/sessionWorkspace/Workspace'
import { withShortcut } from '@/features/shell/keyboard'
import { useShellNavigation } from '@/features/shell/navigation'
import { useShell } from '@/features/shell/ShellContext'
import { UpdateNotices } from '@/features/shell/UpdateBanner'
import type { UpdateWatch } from '@/features/shell/updates'
import { AppsMenu } from '@/features/sidebar/AppsMenu'
import { ContactList } from '@/features/sidebar/ContactList'
import { GatewayStatusButton } from '@/features/sidebar/GatewayStatusButton'
import { FilterButton, filterEntries } from '@/features/sidebar/SidebarFilter'
import { useScrollEdges } from '@/features/sidebar/scrollEdges'
import { playMode, takeMode } from '@/features/sidebar/sidebarMotion'
import { ResizeEdge } from '@/features/sidebar/ResizeEdge'
import { Snapshot } from '@/features/sidebar/Snapshot'
import type { SidebarWidthControl } from '@/features/sidebar/useSidebarSize'
import { useWorthDoingCount } from '@/features/settings/gateway/WorthDoingRow'
import type { AppModel } from '@/model/AppModel'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useUnreadOnly } from '@/model/sidebar/unread'
import { cn } from '@/lib/utils'
import './sidebar.css'
import { useMacHeader } from './macHeader'

/** Out of sight until the sidebar is pointed at or has the focus; always there on a touch screen, or with its menu open. */
const onPointing =
  'pointer-fine:opacity-0 group-hover/sidebar:opacity-100 group-focus-within/sidebar:opacity-100 aria-expanded:opacity-100 motion-safe:transition-opacity motion-safe:duration-150'

export function Sidebar({
  app,
  gateway,
  watch,
  size,
  selected,
  numbers,
  numberKey
}: {
  app: AppModel
  gateway: GatewayModel
  watch: UpdateWatch
  size: SidebarWidthControl
  selected: string | null
  numbers: Map<string, number>
  numberKey: string
}) {
  const shell = useShell()
  const navigation = useShellNavigation()
  const { isRail } = size
  const [header, folded] = useMacHeader(isRail ? 0 : 4)
  const worthDoing = useWorthDoingCount(gateway)
  const contacts = gateway.sidebarContacts
  const filtering = useUnreadOnly().on
  const aside = useRef<HTMLElement>(null)
  const edges = useScrollEdges()
  // Collapse and Expand are two buttons in two places: the keyboard's focus goes from one to the other.
  const refocus = useRef(false)
  const toggle = () => {
    refocus.current = true
    shell.toggleSidebar()
  }
  useLayoutEffect(() => {
    if (!refocus.current) return
    refocus.current = false
    aside.current?.querySelector<HTMLElement>('[data-sidebar-toggle]')?.focus({ preventScroll: true })
  }, [isRail])

  return (
    <aside
      ref={aside}
      aria-label="Chats"
      data-mode={isRail ? 'rail' : 'list'}
      className="sidebar-shell group/sidebar relative h-full shrink-0 border-e border-border bg-window"
      style={{ width: `var(--sidebar-column, ${size.width}px)` }}
    >
      <Snapshot stamp={isRail ? 'rail' : 'list'} take={() => takeMode(aside.current)} play={(before) => playMode(aside.current, before)} />
      <div className="h-full overflow-clip">
        {/* Its final width from the start, less the border: the moving edge uncovers it and nothing reflows on the way. */}
        <div className="flex h-full flex-col" style={{ width: `calc(var(--sidebar-column, ${size.width}px) - 1px)` }}>
          <header data-words="" data-mac-sidebar-header={isRail ? 'rail' : 'list'} ref={header} className={cn('flex h-[58px] shrink-0 items-center', isRail ? 'justify-center' : 'gap-0.5 px-[clamp(4px,calc((100%_-_211px)/2),12px)]')}>
            <ModeSwitch gateway={gateway} rail={isRail} />
            {!isRail && (
              <div data-mac-sidebar-actions="4" className="contents">
                {/* A narrow Mac window drops these from the start, so the ones after them stay put; More has them then. */}
                {folded < 1 && <FilterButton gateway={gateway} size={30} className={cn('ms-auto', !filtering && onPointing)} />}
                {folded < 2 && <IconButton size={30} look="plain" label="Collapse Sidebar" tip={withShortcut('Collapse Sidebar', 'toggleSidebar')} icon={PanelLeft} onClick={toggle} data-sidebar-toggle="" className={onPointing} />}
                <IconButton size={32} look="plain" label="Search" tip={withShortcut('Search', 'search')} icon={Search} onClick={() => shell.setPalette(true)} />
                <NewButton size={32} />
              </div>
            )}
          </header>

          <nav ref={edges} aria-label="Chat list" className="thin-scroll scroll-edges min-h-0 flex-1 overflow-x-hidden overflow-y-auto">
            {contacts.length ? (
              <ContactList
                gateway={gateway}
                layout={isRail ? 'rail' : 'mac'}
                query=""
                selected={selected}
                onOpen={(id) => navigation.openContact(id)}
                onRemoved={(id, next) => {
                  // The chat below it opens, or the one above; with none left, nothing.
                  if (id !== selected) return
                  if (next) navigation.openContact(next, { replace: true })
                  else navigation.closeChat()
                }}
                numbers={numbers}
                numberKey={numberKey}
              />
            ) : (
              !isRail && <EmptyList gateway={gateway} />
            )}
          </nav>

          {isRail ? (
            // In a short window the buttons scroll too, so the chats keep half of it.
            <footer data-words="" className="thin-scroll flex max-h-1/2 shrink-0 flex-col items-center gap-1 overflow-x-hidden overflow-y-auto pt-2 pb-3.5 *:shrink-0">
              {size.canLeaveRail && <IconButton look="plain" label="Expand Sidebar" tip={withShortcut('Expand Sidebar', 'toggleSidebar')} tipSide="right" icon={PanelLeft} onClick={toggle} data-sidebar-toggle="" />}
              <GatewayStatusButton app={app} gateway={gateway} railWatch={watch} worthDoing={worthDoing} />
            </footer>
          ) : (
            <footer data-words="" className="flex shrink-0 flex-col gap-2 px-2.5 pt-2 pb-2.5">
              <UpdateNotices watch={watch} />
              <div className="flex items-center gap-1">
                <GatewayStatusButton app={app} gateway={gateway} />
                <AppsMenu
                  gateway={gateway}
                  folded={[
                    ...(folded > 0 ? [{ kind: 'sub' as const, icon: ListFilter, label: filtering ? 'Filter · Unread Only' : 'Filter', entries: filterEntries(gateway) }] : []),
                    ...(folded > 1 ? [{ kind: 'item' as const, icon: PanelLeft, label: withShortcut('Collapse Sidebar', 'toggleSidebar'), onSelect: toggle }] : [])
                  ]}
                />
                <IconButton
                  look="plain"
                  label="Settings"
                  tip={worthDoing > 0 ? `Settings: ${worthDoingWords(worthDoing)}` : withShortcut('Settings', 'settings')}
                  tipSide="top"
                  icon={Settings}
                  onClick={() => navigation.openSettings()}
                  aria-description={worthDoing > 0 ? `${worthDoingWords(worthDoing)} in Settings › Gateway` : undefined}
                />
              </div>
            </footer>
          )}
        </div>
      </div>

      <ResizeEdge size={size} label="Sidebar width" onToggle={shell.toggleSidebar} />
    </aside>
  )
}

const worthDoingWords = (count: number) => `${count} ${count === 1 ? 'thing' : 'things'} worth doing`

/** The +: opens New Bot at once, which has a way to New Room. */
export function NewButton({ look = 'plain', size = 32 }: { look?: 'plain' | 'round'; size?: number }) {
  const shell = useShell()
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button
          type="button"
          aria-label="New Bot or Room"
          onClick={shell.newBot}
          className={cn(
            'inline-flex shrink-0 cursor-pointer items-center justify-center rounded-full text-ink outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50',
            look === 'round' ? 'bg-floating shadow-float hover:bg-selection' : 'text-secondary-ink hover:bg-selection hover:text-ink'
          )}
          style={{ width: size, height: size }}
        >
          <Plus className="size-[18px]" strokeWidth={1.75} aria-hidden="true" />
        </button>
      </TooltipTrigger>
      <TooltipContent side="bottom">New Bot or Room</TooltipContent>
    </Tooltip>
  )
}

/** The list with nothing in it. Offline, the app retries by itself; Try Again doesn't wait for the next try. */
export function EmptyList({ gateway, large = false }: { gateway: GatewayModel; large?: boolean }) {
  const state = gateway.linkState
  const loading = state.kind === 'online' && gateway.rosterReads === 0 && !gateway.isDemo
  return (
    <div className={cn('flex flex-col items-center gap-3 px-5 py-10 text-center text-secondary-ink', large ? 'text-[15px]' : 'text-[13px]')}>
      <p>{loading ? 'Loading your Bots…' : emptyListText(state)}</p>
      {offersTryAgain(state) && (
        <Button size="sm" variant="secondary" onClick={() => gateway.reconnect()}>
          Try Again
        </Button>
      )}
    </div>
  )
}
