import { ChevronDown, ChevronLeft, ListTree, Search, Share, ShieldCheck, SlidersHorizontal, SquarePen, SquarePlus, Wrench, X } from 'lucide-react'
import { type ReactNode, useRef, useState } from 'react'
import { IconButton } from '@/components/IconButton'
import { DropdownMenuEntries, type MenuEntry, separator } from '@/components/menu'
import { DropdownMenu, DropdownMenuContent, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { useShell } from '@/features/shell/ShellContext'
import { useShortcut } from '@/features/shell/useShortcuts'
import { type ChatFinder, useLoadedFinder } from '@/features/thread/chatFinder'
import { showChatOutline } from '@/features/thread/ChatOutline'
import { askExportChat } from '@/features/thread/ExportChatSheet'
import { showApprovalSettings } from '@/features/thread/ApprovalSettings'
import { NotAskingButton } from '@/features/thread/NotAsking'
import { showSessionTools } from '@/features/thread/SessionTools'
import { sessionContact } from '@/model/chat/workspace'
import { botName } from '@/model/chat/approvalModes'
import { offersExport } from '@/model/chat/chatExport'
import { useActiveGateway, useThread } from '@/model/react'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import type { DuplicateAction } from './DuplicateSession'
import { SessionModel, SessionModelSheet } from './SessionModel'
import { otherProfile, sessionMenu, SessionNameForm, type WorkspaceRow } from './SessionSidebar'
import './session.css'

function SessionNotAsking({ contactId, phone }: { contactId: string; phone: boolean }) {
  const gateway = useActiveGateway()
  const contact = gateway?.contact(contactId)
  return gateway && contact ? <NotAskingButton gateway={gateway} contact={contact} name={botName(gateway, contact)} phone={phone} /> : null
}

interface SessionPaneProps {
  row: WorkspaceRow | null
  /** The page a session starts from, shown while none is open. */
  start: ReactNode
  phone: boolean
  /** Keeps this session's tab and goes to the new session page. */
  onNewTab: () => void
  /** While there is another tab to go to. */
  onCloseTab?: () => void
  /** A phone's open tabs. */
  tabs?: ReactNode
  onBack: () => void
  onNew: () => void
  onRename: (name: string) => void
  onPin: (pinned: boolean) => void
  onArchive: () => void
  /** Absent when there's nothing to duplicate. */
  duplicate?: DuplicateAction | null
  /** Absent when another device couldn't open it. */
  handOff?: (() => void) | null
  children: ReactNode
}

export function SessionPane({ row, start, phone, onNewTab, onCloseTab, tabs, onBack, onNew, onRename, onPin, onArchive, duplicate, handOff, children }: SessionPaneProps) {
  return (
    <section aria-label={row?.title || 'New session'} className="session-pane flex h-full min-h-0 min-w-0 flex-1 flex-col overflow-clip bg-pane text-ink">
      {(row || phone) && (
        <header className={cn('relative z-[5] flex shrink-0 items-center gap-1 px-3', phone ? 'h-[60px]' : 'h-[58px]')}>
          {phone && <IconButton label="Back to sessions" icon={ChevronLeft} size={44} look="plain" className="-ms-1.5 text-ink rtl:[&_svg]:scale-x-[-1]" onClick={onBack} />}
          {/* Only the header's draft and open menu belong to a particular row. */}
          <div className="flex min-w-0 flex-1">{row && <SessionTitle key={row.id} row={row} phone={phone} onNewTab={onNewTab} onCloseTab={onCloseTab} onRename={onRename} onPin={onPin} onArchive={onArchive} duplicate={duplicate} handOff={handOff} />}</div>
          {row && <SessionNotAsking key={`asking-${row.id}`} contactId={sessionContact(row.id)} phone={phone} />}
          {/* A phone has the same in the title's menu. */}
          {row && !phone && <SessionModel key={row.id} contactId={sessionContact(row.id)} />}
          {tabs}
          {/* Beside the list, its own New session is already in view. */}
          {phone && row && <IconButton label="New session" icon={SquarePen} size={44} look="plain" className="-me-1.5 text-ink" onClick={onNew} />}
        </header>
      )}
      {row ? (
        <div className="relative min-h-0 min-w-0 flex-1">{children}</div>
      ) : start}
    </section>
  )
}

type SessionTitleProps = Pick<SessionPaneProps, 'phone' | 'onNewTab' | 'onCloseTab' | 'onRename' | 'onPin' | 'onArchive' | 'duplicate' | 'handOff'> & { row: WorkspaceRow }

function SessionTitle({ row, phone, onNewTab, onCloseTab, onRename, onPin, onArchive, duplicate, handOff }: SessionTitleProps) {
  const shell = useShell()
  const gateway = useActiveGateway()
  const [editing, setEditing] = useState(false)
  const renaming = useRef(false)
  const trigger = useRef<HTMLButtonElement>(null)
  const contactId = sessionContact(row.id)
  const thread = useThread(contactId)
  const finder = useLoadedFinder(contactId)
  // Find takes the focus once the menu has closed.
  const finding = useRef<ChatFinder | null>(null)
  const [modelOpen, setModelOpen] = useState(false)
  const exports = () => {
    const contact = gateway?.contact(contactId)
    if (!gateway || !contact || !offersExport(gateway, thread)) return null
    // The file takes the session's name.
    return () => askExportChat(shell, gateway, { ...contact, name: row.title.trim() || contact.name }, thread)
  }
  useShortcut('exportChat', () => {
    const run = exports()
    if (!run) return false
    run()
  })
  const goTo = () => {
    const contact = gateway?.contact(contactId)
    if (!gateway || !contact || !thread || !finder) return false
    showChatOutline(shell, gateway, { ...contact, name: row.title.trim() || contact.name }, thread)
  }
  useShortcut('chatOutline', goTo)
  const rename = () => {
    renaming.current = true
    setEditing(true)
  }

  if (editing) {
    return (
      <SessionNameForm
        name={row.title}
        className={cn('w-full max-w-md', phone && 'h-11')}
        buttonClass={phone ? 'size-11' : undefined}
        onSave={onRename}
        onClose={(refocus) => {
          renaming.current = false
          setEditing(false)
          if (refocus) requestAnimationFrame(() => trigger.current?.focus({ preventScroll: true }))
        }}
      />
    )
  }

  const title = row.title.trim() || 'Untitled session'
  const status = [row.unavailable && 'Unavailable', row.running && 'Working', row.archived && 'Archived', otherProfile(row) && `Profile: ${otherProfile(row)}`].filter(Boolean).join(' · ')
  const runExport = exports()
  const chatEntries: MenuEntry[] = []
  if (finder) chatEntries.push({ kind: 'item', label: 'Find in Session', icon: Search, onSelect: () => { finding.current = finder } })
  if (finder && thread) chatEntries.push({ kind: 'item', label: 'Go To…', icon: ListTree, onSelect: () => { goTo() } })
  if (phone && thread?.model) chatEntries.push({ kind: 'item', label: 'Model and context', icon: SlidersHorizontal, onSelect: () => setModelOpen(true) })
  if (gateway) chatEntries.push({ kind: 'item', label: 'Tools and profile', icon: Wrench, onSelect: () => showSessionTools(shell, gateway, contactId) })
  if (gateway) chatEntries.push({ kind: 'item', label: 'Approvals…', icon: ShieldCheck, onSelect: () => showApprovalSettings(shell, gateway, contactId) })
  if (runExport) chatEntries.push({ kind: 'item', label: 'Export Session…', icon: Share, onSelect: runExport })
  const tabEntries: MenuEntry[] = [{ kind: 'item', label: 'New tab', icon: SquarePlus, onSelect: onNewTab }]
  if (onCloseTab) tabEntries.push({ kind: 'item', label: 'Close tab', icon: X, onSelect: onCloseTab })
  return (
    <>
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <button
          ref={trigger}
          type="button"
          aria-label={`Session actions for ${title}`}
          aria-description={status || undefined}
          title={otherProfile(row) ? `${title} · ${otherProfile(row)}` : title}
          onKeyDown={(event) => {
            if (event.key === 'F2') {
              event.preventDefault()
              rename()
            }
          }}
          className={cn('group/title flex min-w-0 cursor-pointer items-center gap-2 rounded-[10px] outline-none hover:bg-ink/5 focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-expanded:bg-ink/5 motion-safe:transition-colors', phone ? 'h-11 px-2' : 'h-9 px-2.5')}
        >
          <span className="flex min-w-0 flex-col items-start">
            <span dir={textDirection(title)} className={cn('max-w-full truncate font-medium', phone ? 'text-[17px]' : 'text-[15px]', otherProfile(row) ? 'leading-5' : 'leading-6')}>{title}</span>
            {otherProfile(row) && <bdi className="max-w-full truncate text-[12px] leading-4 text-secondary-ink">{otherProfile(row)}</bdi>}
          </span>
          {row.running && !row.unavailable && <span aria-hidden="true" className="session-working size-2 shrink-0 rounded-full bg-online" />}
          {(row.unavailable || row.archived) && <span aria-hidden="true" className="shrink-0 text-[13px] text-secondary-ink">{row.unavailable ? 'Unavailable' : 'Archived'}</span>}
          <ChevronDown aria-hidden="true" className="size-3.5 shrink-0 text-secondary-ink/70 group-hover/title:text-ink" />
        </button>
      </DropdownMenuTrigger>
      <DropdownMenuContent
        align="start"
        onCloseAutoFocus={(event) => {
          // The inline editor has already claimed focus when Rename closes this menu.
          if (renaming.current) event.preventDefault()
          if (!finding.current) return
          event.preventDefault()
          finding.current.open()
          finding.current = null
        }}
      >
        <DropdownMenuEntries entries={[...chatEntries, separator, ...tabEntries, separator, ...sessionMenu(row, { rename, duplicate, handOff, pin: onPin, archive: onArchive })]} />
      </DropdownMenuContent>
    </DropdownMenu>
    {phone && thread?.model && <SessionModelSheet contactId={contactId} open={modelOpen} onOpenChange={setModelOpen} />}
    </>
  )
}
