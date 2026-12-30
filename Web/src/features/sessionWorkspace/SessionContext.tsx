/**
 * Whose setup a new session uses. Sessions and Bots are different things: a session is a conversation
 * of its own, on the shared work profile unless you pick a Bot's for its tools and memory.
 */
import { ChevronDown, SlidersHorizontal } from 'lucide-react'
import { DropdownMenu, DropdownMenuContent, DropdownMenuLabel, DropdownMenuRadioGroup, DropdownMenuRadioItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { cn } from '@/lib/utils'
import type { SessionWorkspace } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { hasStartDraft } from './startSession'

const note = 'px-2.5 text-xs leading-4 text-secondary-ink'

export function SessionContext({ gateway, workspace }: { gateway: GatewayModel; workspace: SessionWorkspace }) {
  const { profiles, newProfile } = workspace
  const others = [...profiles].filter(([id]) => id !== 'default')
  if (others.length === 0) return null
  const special = newProfile !== 'default'
  const label = profiles.get(newProfile)
  const row = (id: string, name: string, about?: string) => (
    <DropdownMenuRadioItem key={id} value={id} aria-label={name}>
      <span className="flex min-w-0 flex-1 flex-col">
        <bdi className="truncate text-start">{name}</bdi>
        {about && <span className="text-xs leading-4 text-secondary-ink">{about}</span>}
      </span>
      {/* Its words wait there, out of sight until it's picked again. */}
      {id !== newProfile && hasStartDraft(gateway, id) && <span className="shrink-0 text-xs text-secondary-ink">Draft</span>}
    </DropdownMenuRadioItem>
  )
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <button type="button" disabled={workspace.creating} aria-label={`Profile for new sessions: ${label}`} title="Choose whose tools and memory this session uses"
          className={cn('flex h-8 min-w-0 cursor-pointer items-center gap-1.5 rounded-full px-2.5 text-[13px] outline-none hover:bg-ink/5 hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-expanded:bg-ink/5 disabled:cursor-default disabled:opacity-60 motion-safe:transition-colors pointer-coarse:h-11', special ? 'bg-ink/5 text-ink' : 'text-secondary-ink')}>
          <SlidersHorizontal className="size-3.5 shrink-0" aria-hidden="true" />
          {special ? <bdi className="truncate">{label}</bdi> : 'Advanced'}
          <ChevronDown className="size-3.5 shrink-0" aria-hidden="true" />
        </button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-[min(300px,calc(100vw-24px))]">
        <DropdownMenuRadioGroup value={newProfile} onValueChange={(value) => workspace.chooseProfile(value)}>
          {row('default', profiles.get('default') ?? 'Default', 'Shared work profile, used unless you change it')}
          <DropdownMenuSeparator />
          <DropdownMenuLabel>Use a Bot’s setup</DropdownMenuLabel>
          <p className={cn(note, 'pb-1.5')}>This session gets that Bot’s tools and memory. It stays separate from your chat with the Bot.</p>
          {others.map(([id, name]) => row(id, name))}
        </DropdownMenuRadioGroup>
        <DropdownMenuSeparator />
        <p className={cn(note, 'py-1.5')}>For this session only. Each one keeps its own unsent draft.</p>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
