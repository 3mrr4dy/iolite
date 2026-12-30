/** The collapsed Sessions sidebar: the switch, New session, a quiet mark for the latest sessions that brings their list up over the chat, and the gateway button, whose menu holds Search, Apps and Settings. */
import { List, PanelLeft, Plus } from 'lucide-react'
import type { ReactNode } from 'react'
import { IconButton } from '@/components/IconButton'
import { withShortcut } from '@/features/shell/keyboard'
import type { UpdateWatch } from '@/features/shell/updates'
import { GatewayStatusButton } from '@/features/sidebar/GatewayStatusButton'
import { useWorthDoingCount } from '@/features/settings/gateway/WorthDoingRow'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useApp } from '@/model/react'
import type { WorkspaceRow } from '@/model/chat/workspace'
import { cn } from '@/lib/utils'
import type { useSessionsPeek } from './useSessionsPeek'

const marks = 5

export function SessionRail({ gateway, watch, lead, rows, selected, peek, onNew, onExpand }: {
  gateway: GatewayModel
  watch: UpdateWatch
  lead: ReactNode
  rows: WorkspaceRow[]
  selected: string | null
  peek: ReturnType<typeof useSessionsPeek>
  onNew: () => void
  onExpand: () => void
}) {
  const app = useApp()
  const worthDoing = useWorthDoingCount(gateway)
  const latest = rows.filter((row) => !row.archived).sort((a, b) => b.updatedAt - a.updatedAt).slice(0, marks)
  const open = peek.phase === 'open'
  return (
    // Under the list there's nothing here to reach.
    <div inert={open} className="session-fade flex h-full flex-col items-center">
      <header data-mac-sidebar-header="rail" className="flex h-[58px] shrink-0 items-center">{lead}</header>
      <IconButton look="plain" label="New session" tipSide="right" icon={Plus} onClick={onNew} className="bg-ink/6 text-ink" />
      {/* All the room between the buttons: they keep their own hover, press and tooltip. */}
      <button
        type="button" aria-label="Show sessions" aria-expanded={open} {...peek.trigger}
        className="group/marks mt-2 flex min-h-11 w-full flex-1 cursor-pointer flex-col items-center justify-center gap-[7px] outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset"
      >
        {latest.length === 0 && <List aria-hidden="true" className="size-[18px] text-ink/35 motion-safe:transition-colors group-hover/marks:text-ink/70" />}
        {latest.map((row) => (
          <span key={row.id} aria-hidden="true" className={cn('h-[2px] w-[18px] rounded-full motion-safe:transition-colors motion-safe:duration-150', row.running ? 'bg-online' : row.id === selected ? 'bg-ink/60' : 'bg-ink/15 group-hover/marks:bg-ink/30')} />
        ))}
      </button>
      <footer className="flex shrink-0 flex-col items-center gap-1 pt-2 pb-3.5">
        <IconButton look="plain" label="Expand Sidebar" tip={withShortcut('Expand Sidebar', 'toggleSidebar')} tipSide="right" icon={PanelLeft} onClick={onExpand} data-sidebar-toggle="" />
        <GatewayStatusButton app={app} gateway={gateway} railWatch={watch} worthDoing={worthDoing} />
      </footer>
    </div>
  )
}
