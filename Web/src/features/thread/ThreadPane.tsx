/**
 * Port of UsualUI/Thread/ThreadPane.swift: a Bot's conversation and, under it, the message box
 * (`Composer`). The shell draws the chat's header (name, link note, the Bot's computer, browser and
 * terminal buttons) above this and the terminal drawer below it, so this fills the space between.
 * It's mounted once per open chat (`key` is the contact), which stands in for the Mac's kept
 * transcripts: each chat has its own scroll and its own rows.
 *
 * A file a message names opens beside the conversation, as the Mac's `fileViewer` does, and over
 * the whole page on a phone. Opening one closes the profile, and the profile opening closes it: the
 * chat has room for one panel.
 */
import { type ReactNode, useEffect, useState } from 'react'
import { Button } from '@/components/ui/button'
import { Composer } from '@/features/composer/Composer'
import { FileViewer } from '@/features/files/FileViewer'
import type { ViewedFile } from '@/features/files/fileSource'
import { useColumnDrag } from '@/features/shell/useColumnDrag'
import { useShellNavigation, useShellRoute } from '@/features/shell/navigation'
import { routeHasPanel } from '@/features/shell/routes'
import { useShell } from '@/features/shell/ShellContext'
import { clampedWidth, type PanelSpec, storedPanelWidth } from '@/features/shell/SidePanel'
import { local } from '@/lib/storage'
import { useGateway, useThread } from '@/model/react'
import { useShortcut } from '@/features/shell/useShortcuts'
import { ChatFindingBars } from '@/features/thread/ChatFindBars'
import { ChatSkeleton } from '@/features/thread/ChatSkeleton'
import { ChatFinder, ChatFinderContext } from '@/features/thread/chatFinder'
import { Conversation } from '@/features/thread/Conversation'
import { roomIdOf } from '@/model/rooms/room'
import '@/features/thread/ChatCardBars'
import '@/features/composer/ProcessesBar'
import '@/features/composer/BranchesBar'
import '@/features/thread/thread.css'

/** The file beside a chat until you drag it, and how far it goes. */
const filePanel: PanelSpec = { key: 'fileViewerWidth', ideal: 390, min: 320, max: 640, closeTitle: 'Close File' }

export function ThreadPane({ gatewayId, contactId }: { gatewayId: string; contactId: string }) {
  const gateway = useGateway(gatewayId)
  const thread = useThread(contactId)
  const contact = gateway?.contact(contactId) ?? null
  if (!gateway || !contact) return null
  return (
    <ConversationFrame gatewayId={gatewayId} contactId={contactId}>
      {(openFile) => {
        if (!thread) return <Centred>No messages yet</Centred>
        if (thread.phase === 'loading') {
          return (
            <ChatSkeleton label={`Loading ${contact.name}’s chat`}>
              <SlowLoadingNote name={contact.name} since={thread.loadingSince} />
            </ChatSkeleton>
          )
        }
        if (thread.phase === 'failed') return <LoadFailed text={thread.failure ?? `${contact.name}’s chat didn’t load.`} onRetry={() => thread.open()} />
        return <Conversation gateway={gateway} contact={contact} thread={thread} openFile={openFile} />
      }}
    </ConversationFrame>
  )
}

/** A chat's or room's conversation over its message box, with a file a message names beside it (over the page on a phone). */
export function ConversationFrame({ gatewayId, contactId, children }: { gatewayId: string; contactId: string; children: (openFile: (file: ViewedFile) => void) => ReactNode }) {
  const shell = useShell()
  const route = useShellRoute()
  const navigation = useShellNavigation()
  const [file, setFile] = useState<ViewedFile | null>(null)
  const panelShown = routeHasPanel(route)
  const finder = useFinderShortcuts()

  // The profile or the room's details opening takes the file's place.
  useEffect(() => {
    if (panelShown) setFile(null)
  }, [panelShown])

  const openFile = (next: ViewedFile) => {
    if (panelShown && !shell.isPhone) navigation.closeDetails()
    setFile(next)
  }
  const viewer = file && <FileViewer gatewayId={gatewayId} file={file} contactId={contactId} onClose={() => setFile(null)} />

  return (
    <div className="flex h-full min-h-0">
      <div className="flex min-w-0 flex-1 flex-col">
        <div className="chat-frame relative min-h-0 flex-1">
          <ChatFinderContext.Provider value={finder}>
            {children(openFile)}
            <ChatFindingBars isRoom={roomIdOf(contactId) !== null} />
          </ChatFinderContext.Provider>
        </div>
        <Composer gatewayId={gatewayId} contactId={contactId} />
      </div>
      {viewer && (shell.isPhone ? <div className="push-in fixed inset-0 z-40 bg-pane pt-[env(safe-area-inset-top)]">{viewer}</div> : <FileSide>{viewer}</FileSide>)}
    </div>
  )
}

/**
 * This pane's finder (ChatFinder.swift), and its keys: Find (⌥⌘F; ⌘F is the browser's) and your
 * previous and next message (⌥⇧↑ and ⌥⇧↓; ⌥↑ and ⌥↓ go from chat to chat on the web). With a draft
 * in the box, those two move through it as they always do.
 */
function useFinderShortcuts(): ChatFinder {
  const [finder] = useState(() => new ChatFinder())
  useEffect(() => () => finder.dispose(), [finder])
  useShortcut('findInChat', () => finder.open())
  const yours = (by: number) => (event: KeyboardEvent) => {
    const target = event.target
    if ((target instanceof HTMLTextAreaElement || target instanceof HTMLInputElement) && target.value !== '') return false
    finder.stepYours(by)
  }
  useShortcut('previousOfYours', yours(-1))
  useShortcut('nextOfYours', yours(1))
  return finder
}

/** Why a conversation didn't load, and Try Again. */
export function LoadFailed({ text, onRetry }: { text: string; onRetry: () => void }) {
  return (
    <Centred>
      <p className="text-center">{text}</p>
      <Button variant="outline" size="sm" onClick={onRetry}>
        Try Again
      </Button>
    </Centred>
  )
}

export function Centred({ children }: { children: ReactNode }) {
  return <div className="flex h-full flex-col items-center justify-center gap-2.5 px-8 text-[13px] text-secondary-ink">{children}</div>
}

/** Port of LinkNotes.swift's `SlowLoadingNote`: after ten seconds of loading, says the wait is the network's. */
export function SlowLoadingNote({ name, since, delay = 10_000 }: { name: string; since: number | null; delay?: number }) {
  const [shown, setShown] = useState(false)
  useEffect(() => {
    setShown(false)
    if (since === null) return
    const timer = setTimeout(() => setShown(true), Math.max(0, since + delay - Date.now()))
    return () => clearTimeout(timer)
  }, [since, delay])
  if (!shown) return null
  return (
    <p role="status" className="max-w-sm pt-1 text-center text-[13px] text-secondary-ink">
      {name}’s chat is still loading. The network is slow, so this can take a minute.
    </p>
  )
}

/** The file beside the chat: drag its leading edge to resize it, as the profile's. Its own header has Download and Close. */
function FileSide({ children }: { children: ReactNode }) {
  const [width, setWidth] = useState(() => storedPanelWidth(filePanel))
  const [preview, setPreview] = useState<number | null>(null)
  const resize = (next: number) => {
    const kept = clampedWidth(filePanel, next)
    local.set(filePanel.key, String(Math.round(kept)))
    setWidth(kept)
  }
  const shown = preview ?? width
  const drag = useColumnDrag(shown, setPreview, resize, (start, delta) => clampedWidth(filePanel, start + delta), 'right')
  return (
    <aside aria-label="File" className="panel-slide-in relative flex h-full shrink-0 flex-col overflow-hidden border-l border-border" style={{ width: shown }}>
      {children}
      <div
        role="separator"
        aria-label="Resize File"
        aria-orientation="vertical"
        aria-valuemin={filePanel.min}
        aria-valuemax={filePanel.max}
        aria-valuenow={Math.round(shown)}
        tabIndex={0}
        className="absolute inset-y-0 left-0 z-10 w-1 cursor-col-resize touch-none select-none outline-none focus-visible:bg-ring/50"
        onKeyDown={(event) => {
          const next = { ArrowLeft: width + 16, ArrowRight: width - 16, Home: filePanel.min, End: filePanel.max }[event.key]
          if (next === undefined || event.metaKey || event.ctrlKey || event.altKey) return
          event.preventDefault()
          resize(next)
        }}
        {...drag}
      />
    </aside>
  )
}
