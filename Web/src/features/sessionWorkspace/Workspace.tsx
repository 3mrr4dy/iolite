/** Bots and visible Hermes sessions share chat controls, never a list, draft or selection. The sidebar's size is the shell's, one for both. */
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import { useLocation, useNavigate, useNavigationType } from 'react-router'
import { Bot, MessagesSquare, PanelLeft } from 'lucide-react'
import { IconButton } from '@/components/IconButton'
import { toast } from 'sonner'
import { cn } from '@/lib/utils'
import { emptyListText } from '@/gateway/linkStatus'
import { useModel } from '@/model/observable'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { draftSyncOf } from '@/model/chat/draftSync'
import { copyBlock, copySession } from '@/model/chat/sessionCopy'
import { sessionContact, workspaceOf, type WorkspaceRow } from '@/model/chat/workspace'
import { gatewayPath } from '@/features/shell/routes'
import { chatNumber, withShortcut } from '@/features/shell/keyboard'
import { ShellPages } from '@/features/shell/ShellPages'
import { useShell } from '@/features/shell/ShellContext'
import { useShortcut } from '@/features/shell/useShortcuts'
import type { UpdateWatch } from '@/features/shell/updates'
import { ResizeEdge } from '@/features/sidebar/ResizeEdge'
import { expandedWidth, storedListWidth } from '@/features/sidebar/sidebarWidth'
import { type SidebarWidthControl, useWindowWidth } from '@/features/sidebar/useSidebarSize'
import { ThreadPane } from '@/features/thread/ThreadPane'
import { composerState } from '@/features/composer/composerState'
import { SessionSidebar } from './SessionSidebar'
import { SessionFooter } from './SessionFooter'
import { SessionPane } from './SessionPane'
import { NewSession, PricierModel } from './NewSession'
import { settleProfile, type StartMessage, startSession } from './startSession'
import { SessionDraft } from './SessionDraft'
import { SessionDraftConflict } from './SessionDraftConflict'
import { type DuplicateAction, DuplicateSheet } from './DuplicateSession'
import { continueElsewhere } from './handOff'
import { SessionBranch, type StartBranch } from './SessionBranch'
import { branchTitle } from './branchContext'
import { SessionRail } from './SessionRail'
import { useSessionsPeek } from './useSessionsPeek'
import { SessionPlaceholder } from './SessionStates'
import { SessionFindRequest } from './SessionFindRequest'
import { SessionTabCount, SessionTabStrip } from './SessionTabStrip'
import { sessionTabsOf } from './sessionTabs'

const path = (gateway: GatewayModel, session?: string | null) =>
  gatewayPath(gateway.id) + '/sessions' + (session ? '/' + encodeURIComponent(session) : '')

/** The browser's own history entry, which moves before the router has drawn it. */
const entryKey = () => (window.history.state as { key?: string } | null)?.key

/** The new session page's name among a phone's pages. No session has it: an ID is never empty. */
const newPage = ''

/** To the message box, unless you're in another field. A touch screen's keyboard waits for a tap. */
function focusBox() {
  const focused = document.activeElement
  if (!window.matchMedia('(pointer: fine)').matches || focused instanceof HTMLInputElement || focused instanceof HTMLTextAreaElement) return
  document.querySelector<HTMLElement>('main [data-typing-target]')?.focus({ preventScroll: true })
}

/** Bots or Sessions, as two icons for a sidebar's top row: 68 px wide (78 for touch, 62 in the rail), with no margins of its own. */
export function ModeSwitch({ gateway, rail = false, active = false, phone = false }: { gateway: GatewayModel; rail?: boolean; active?: boolean; phone?: boolean }) {
  const navigate = useNavigate()
  const location = useLocation()
  const choose = (sessions: boolean) => {
    const base = gatewayPath(gateway.id)
    // React can still be presenting the previous mode after the router has
    // changed the URL. A quick second click must win over that pending switch.
    if (sessions === active) {
      const current = window.location.pathname
      const switchingBack = active
        ? current === base || current.startsWith(base + '/c/') || current.startsWith(base + '/r/')
        : current === base + '/sessions' || current.startsWith(base + '/sessions/')
      if (switchingBack) navigate(location.pathname + location.search, { replace: true, state: location.state })
      return
    }
    if (sessions) {
      const from = location.pathname.startsWith(base + '/') ? location.pathname + location.search : base
      const { last } = workspaceOf(gateway)
      navigate(path(gateway, phone ? null : last), { state: { bots: from, newTab: !phone && last === null && sessionTabsOf(gateway).blank } })
    } else {
      const previous: unknown = location.state?.bots
      navigate(typeof previous === 'string' && (previous === base || previous.startsWith(base + '/c/') || previous.startsWith(base + '/r/')) ? previous : base)
    }
  }
  return (
    <div role="group" aria-label="Conversation mode" className={cn('inline-flex shrink-0 items-center gap-0.5 rounded-full bg-ink/5', rail ? 'p-0.5' : 'p-[3px] pointer-coarse:gap-0')}>
      {([['Bots', Bot], ['Sessions', MessagesSquare]] as const).map(([name, icon], index) => {
        const pressed = active === (index === 1)
        return (
          <IconButton key={name} label={name} icon={icon} look="plain" size={rail ? 28 : 30} pressed={pressed} onClick={() => choose(index === 1)}
            className={cn(
              rail ? '[&_svg]:size-[15px]' : 'pointer-coarse:size-9!',
              pressed ? 'bg-segment text-ink shadow-xs hover:bg-segment dark:bg-ink/12 dark:shadow-none dark:hover:bg-ink/12' : 'hover:bg-transparent'
            )} />
        )
      })}
    </div>
  )
}

export function Workspace({ gateway, selected: routed, phone, watch, size }: { gateway: GatewayModel; selected: string | null; phone: boolean; watch: UpdateWatch; size: SidebarWidthControl }) {
  const workspace = useModel(workspaceOf(gateway))
  const { showDialog } = useShell()
  const location = useLocation()
  const navigate = useNavigate()
  // The router draws a new address in a transition: until then the last session would stay on screen, and take
  // what you type. A switch made here shows at once, and only while its entry is the browser's current one.
  const [going, setGoing] = useState<{ id: string | null; newTab: boolean; key: string } | null>(null)
  const ahead = going && going.key !== location.key && going.key === entryKey() ? going : null
  const selected = ahead ? ahead.id : routed
  const live = gateway.onlineLink
  const link = gateway.linkState
  // Until the list was read on this connection, "no sessions" isn't known.
  const pending = !gateway.isDemo && (link.kind === 'connecting' || (!!live && workspace.loadedOn !== gateway.connection && !workspace.listError))
  const loading = workspace.loading || pending
  const offline = link.kind === 'offline' ? emptyListText(link) : null
  // A failed start stays until you write, go elsewhere or send again.
  const [dismissed, setDismissed] = useState(false)
  const createError = dismissed ? null : workspace.createError
  const here = useRef(true)
  const requested = useRef(selected)
  requested.current = selected
  const profileList = JSON.stringify([...workspace.profiles.keys()].sort())
  useEffect(() => {
    here.current = true
    const refresh = () => void workspace.refresh(requested.current)
    refresh()
    if (live) setDismissed(true)
    let timer: ReturnType<typeof setTimeout> | undefined
    let stale = false
    // A change that arrives during a read or a start waits for it, then the list is read again.
    const flush = () => {
      timer = undefined
      if (!stale || document.hidden) return
      if (workspace.loading || workspace.creating) {
        timer = setTimeout(flush, 600)
        return
      }
      stale = false
      refresh()
    }
    const changed = () => {
      if (!live) return
      stale = true
      if (!document.hidden) timer ??= setTimeout(flush, 1200)
    }
    const off = gateway.events.on('event', event => { if ((event.type as string) === 'sessions.changed' && workspace.concerns(event.payload)) changed() })
    document.addEventListener('visibilitychange', changed)
    return () => {
      here.current = false
      clearTimeout(timer)
      off()
      document.removeEventListener('visibilitychange', changed)
    }
  }, [workspace, live, gateway, gateway.connection, profileList])
  const rows = workspace.rows
  const row = rows.find((item) => item.id === selected)
  const active = row?.unavailable ? undefined : row?.id
  useEffect(() => {
    if (active) workspace.attach(active)
    gateway.setVisibleContact(active ? sessionContact(active) : null)
  }, [gateway, active, workspace, live, gateway.connection])
  useEffect(() => () => gateway.setVisibleContact(null), [gateway])
  // Again once the list is read: only sessions in it take part.
  useEffect(() => draftSyncOf(gateway).watch(active ?? null), [gateway, active, workspace.loadedOn])
  // A New tab page says so in its history entry, so Back, Forward and a reload find it as it was.
  const blankPage = selected === null && (ahead ? ahead.newTab : location.state?.newTab === true)
  const select = (id: string | null, replace = false, newTab = false) => {
    setDismissed(true)
    navigate(path(gateway, id), { state: { ...location.state, newTab }, replace })
    const key = entryKey()
    // With any tab added or closed just before, in one paint.
    if (key) flushSync(() => setGoing({ id, newTab, key }))
  }
  // For a sheet that outlives the draw it was opened from.
  const latestSelect = useRef(select)
  latestSelect.current = select
  const tabs = useModel(sessionTabsOf(gateway))
  // A kept id is only a wish: a tab shows, and opens, what this gateway lists now.
  const tabRows = tabs.ids.flatMap((id) => rows.find((item) => item.id === id && !item.unavailable) ?? [])
  const tabIds = tabRows.map((item) => item.id)
  const returned = useRef(false)
  const popped = useNavigationType() === 'POP'
  returned.current = popped && !ahead
  useEffect(() => {
    if (active) tabs.show(active, returned.current)
  }, [tabs, active])
  // Left as it is while a session opens: that's when it decides where the session goes.
  useEffect(() => {
    if (selected === null) tabs.setBlank(blankPage)
    // Coming back from Bots, it's this page again and not the session before it.
    if (blankPage) workspace.last = null
  }, [tabs, selected, blankPage, workspace])
  // Nor is one missing from a list that has older pages to read, or that was read in part.
  const listed = !gateway.isDemo && !!live && workspace.loadedOn === gateway.connection && !loading && !workspace.listError && !workspace.hasMore
  // A profile the roster hasn't named yet wasn't read, so its tabs aren't gone, only waiting.
  const wasRead = (id: string) => !id.startsWith('@') || [...workspace.profiles.keys()].some((profile) => id.startsWith('@' + encodeURIComponent(profile) + ':'))
  const gone = listed ? tabs.ids.filter((id) => wasRead(id) && !rows.some((item) => item.id === id)).join('/') : ''
  useEffect(() => {
    if (gone) tabs.close(gone.split('/'))
  }, [tabs, gone])
  const openTab = (id: string) => {
    if (!rows.some((item) => item.id === id && !item.unavailable)) return
    tabs.add(id)
    select(id)
  }
  /** New session, however it's asked for: the one page to write on. Asked again there, nothing changes. */
  const newSession = () => {
    if (!blankPage) settleProfile(gateway)
    // Over a phone's list it's a page of its own, which Back leaves.
    if (!blankPage) select(null, selected === null && !phone, true)
    focusBox()
    // A menu that asked for it gives the focus back as it closes.
    setTimeout(() => document.activeElement === document.body && focusBox(), 50)
  }
  const closeTab = (id: string) => {
    const next = tabs.before(id, tabIds)
    tabs.close([id])
    // Coming back from Bots opens the last session: not one you closed.
    if (workspace.last === id) workspace.last = next
    // In place, so Back doesn't bring back what was just closed.
    if (id === selected) select(next, true)
  }
  const closeBlank = () => select(tabs.before(null, tabIds), true)
  // A search in the list, waiting for its session's conversation. Going elsewhere drops it.
  const [finding, setFinding] = useState<{ id: string; query: string } | null>(null)
  useEffect(() => setFinding((request) => (request && request.id !== selected ? null : request)), [selected])
  const find = (id: string, query: string) => {
    setFinding({ id, query })
    if (id !== selected) select(id)
  }
  // The new session page is on screen: on a phone, over the list.
  const writing = useRef(false)
  writing.current = selected === null && (!phone || blankPage)
  const askPrice = (message: string) => new Promise<boolean>((resolve) => showDialog((close) => (
    <PricierModel message={message} answer={(yes) => { resolve(yes); close() }} />
  )))
  const start = async (first: StartMessage) => {
    const base = path(gateway)
    // Gone elsewhere, or on to another profile's draft, you stay there: the session is in the list, or
    // its message is still in the draft.
    // A voice note may reach us after the user switched to another draft.
    // Capture that distinction before startSession resets a one-use profile
    // to Default. Navigation, on the other hand, can change during creation.
    const sentHere = workspace.newProfile === first.profile
    const isShown = () => sentHere && here.current && writing.current && window.location.pathname === base
    const missed = () => toast.error('Couldn’t start the session. Your message is still in New session.')
    if (workspace.creating) {
      // Its voice note's words came while another profile's session was starting.
      if (!isShown()) missed()
      return
    }
    setDismissed(false)
    const sent = await startSession(gateway, first, askPrice)
    if (!sent) return
    const shown = isShown()
    if ('problem' in sent) {
      if (shown) return
      missed()
      // Not the problem of the draft on screen now.
      if (workspace.newProfile !== first.profile) setDismissed(true)
      return
    }
    tabs.add(sent.id)
    if (!shown) return
    // In the page's place, so Back goes to what was before it.
    latestSelect.current(sent.id, true)
    // Ready to type in the new session, unless you're in another field.
    focusBox()
  }
  const branch: StartBranch = async (from, text) => {
    if (workspace.creating) return 'Another session is starting. Try again in a moment.'
    // The sheet says what went wrong, not the new session page.
    setDismissed(true)
    const page = window.location.pathname
    const id = await workspace.create(from.profile)
    if (!id) return workspace.createError ?? 'Couldn’t start the new session. Try again.'
    const key = sessionContact(id)
    // It starts with another conversation's words, which draft sync leaves out.
    draftSyncOf(gateway).keepHere(id)
    // Kept even if you've gone elsewhere: the session is made, and these are its words.
    gateway.drafts.setText(key, text)
    gateway.drafts.save()
    workspace.nameBranch(id, branchTitle(from.title, workspace.rows.map((item) => item.title)))
    tabs.add(id)
    if (!here.current || page !== window.location.pathname) return null
    select(id)
    // Once the sheet has gone, which holds the focus until then. A touch screen's keyboard waits for a tap.
    if (window.matchMedia('(pointer: fine)').matches) setTimeout(() => composerState(gateway.id, key).requestFocus(), 50)
    return null
  }
  const duplicate = (from: WorkspaceRow): DuplicateAction | null => {
    const blocked = copyBlock(gateway, from)
    if (blocked === null) return null
    const copy = async () => {
      const page = window.location.pathname
      const made = await copySession(gateway, from.id)
      if ('problem' in made) return made.problem
      tabs.add(made.id)
      if (here.current && page === window.location.pathname) latestSelect.current(made.id)
      toast('Session duplicated')
      return null
    }
    return { blocked, run: () => showDialog((close) => <DuplicateSheet row={from} onDuplicate={copy} close={close} />) }
  }
  const handOff = (item: WorkspaceRow) => {
    // One only this browser knows of would open nowhere else.
    if (gateway.isDemo || !workspace.isListed(item.id)) return null
    return () => void continueElsewhere(gateway.id, item.id, item.draft === true && !draftSyncOf(gateway).carries(item.id))
  }
  useShortcut('newChat', newSession)
  const rail = !phone && size.isRail
  const peek = useSessionsPeek(rail)
  const windowWidth = useWindowWidth()
  const aside = useRef<HTMLElement>(null)
  const refocus = useRef(false)
  const toggle = () => {
    // What had the focus goes with the old layout: the other toggle takes it.
    const focused = document.activeElement
    refocus.current = !!focused && !!aside.current?.contains(focused) && focused.getAttribute('role') !== 'separator'
    size.toggle()
  }
  useLayoutEffect(() => {
    if (!refocus.current) return
    refocus.current = false
    aside.current?.querySelector<HTMLElement>('[data-sidebar-toggle]')?.focus({ preventScroll: true })
  }, [rail])
  // The last to register a key gets it, and the shell's effects run after this page's: register a pass later.
  const [shellReady, setShellReady] = useState(false)
  useEffect(() => setShellReady(true), [])
  useShortcut('toggleSidebar', toggle, shellReady && !phone)
  // The chat-to-chat keys go between tabs here.
  const step = (by: number) => () => {
    if (tabIds.length < 2) return false
    const at = selected === null ? -1 : tabIds.indexOf(selected)
    select(tabIds[at < 0 ? (by > 0 ? 0 : tabIds.length - 1) : (at + by + tabIds.length) % tabIds.length])
  }
  useShortcut('previousChat', step(-1), shellReady)
  useShortcut('nextChat', step(1), shellReady)
  useShortcut('goToChat', (event) => {
    const number = chatNumber(event)
    const id = number === null || tabIds.length < 2 ? undefined : tabIds[number - 1]
    if (!id) return false
    if (id !== selected) select(id)
  }, shellReady)
  const archive = (id: string, archived: boolean) => {
    const pinned = rows.find((item) => item.id === id)?.pinned === true
    workspace.change(id, { archived, pinned: false })
    if (archived) toast('Session archived', { action: { label: 'Undo', onClick: () => workspace.change(id, { archived: false, pinned }) } })
    if (!archived) return
    tabs.close([id])
    if (workspace.last === id) workspace.last = null
    if (selected === id) select(null)
  }
  const retry = (id: string | null) => {
    if (live || gateway.isDemo) void workspace.refresh(id)
    else gateway.reconnect()
  }
  // Which kind of read is under way: the list's own refresh also sets `loading`.
  const [readingOlder, setReadingOlder] = useState(false)
  const [olderFailed, setOlderFailed] = useState(false)
  const loadOlder = () => {
    if (!workspace.hasMore || !live || loading || readingOlder || workspace.creating) return
    setReadingOlder(true)
    setOlderFailed(false)
    void workspace.loadMore(selected).then(() => setOlderFailed(workspace.listError !== null), () => setOlderFailed(true)).finally(() => setReadingOlder(false))
  }
  // A list that couldn't be read is read again first, by the Try again above it.
  const failedOlder = olderFailed && !loading && !!workspace.listError
  const older = workspace.hasMore ? { loading: readingOlder, failed: failedOlder, disabled: !live || loading || workspace.creating || (!!workspace.listError && !failedOlder), load: loadOlder } : undefined
  // Offline, the gateway button already says so.
  const listError = pending || !link.isOnline ? null : workspace.listError
  const lead = (inRail: boolean) => <ModeSwitch active gateway={gateway} phone={phone} rail={inRail} />
  const list = () => (
    <aside ref={aside} aria-label="Sessions" data-mode={rail ? 'rail' : 'list'} className="sidebar-shell group/sidebar relative flex h-full min-h-0 w-full flex-col border-e border-border bg-window text-ink">
      {rail && <SessionRail gateway={gateway} watch={watch} lead={lead(true)} rows={rows} selected={selected} peek={peek} onNew={newSession} onExpand={toggle} />}
      {/* Over the chat while collapsed, as wide as Expand Sidebar makes it. Expanding keeps this same list, its search and its place. */}
      {(!rail || peek.phase !== 'closed') && (
        <div ref={peek.panel} data-peek={rail ? peek.phase : undefined} inert={peek.phase === 'closing'} style={rail ? { width: expandedWidth(storedListWidth(), windowWidth, 0) } : undefined}
          className={rail ? 'sessions-peek absolute inset-y-0 start-0 z-20 flex flex-col rounded-e-[14px] bg-window' : 'flex min-h-0 flex-1 flex-col'}>
          <SessionSidebar
            lead={lead(false)} phone={phone}
            collapse={!phone && (
              <IconButton size={30} look="plain" label={rail ? 'Expand Sidebar' : 'Collapse Sidebar'} tip={withShortcut(rail ? 'Expand Sidebar' : 'Collapse Sidebar', 'toggleSidebar')} icon={PanelLeft} onClick={toggle} data-sidebar-toggle=""
                className="pointer-fine:opacity-0 group-hover/sidebar:opacity-100 group-focus-within/sidebar:opacity-100" />
            )}
            rows={rows} selected={selected} loading={loading} error={listError} offline={offline} older={older}
            onNew={() => { newSession(); peek.chose() }} onSelect={(id) => { select(id); peek.chose() }} onOpenTab={openTab} onFind={(id, query) => { find(id, query); peek.chose() }} onRetry={() => retry(selected)}
            onRename={(id, title) => workspace.change(id, { title })} onPin={(id, pinned) => workspace.change(id, { pinned })}
            onArchive={archive} duplicate={duplicate} handOff={handOff}
          />
          <SessionFooter gateway={gateway} phone={phone} watch={watch} />
        </div>
      )}
      {!phone && <ResizeEdge size={size} label="Sessions sidebar width" onToggle={toggle} />}
    </aside>
  )
  const recent = rows.filter((item) => !item.archived).sort((a, b) => b.updatedAt - a.updatedAt).slice(0, 5)
  const conversation = (id: string | null) => {
    const item = rows.find((each) => each.id === id) ?? null
    if (id && (!item || item.unavailable)) {
      return (
        <SessionPlaceholder phone={phone} loading={loading && !item} onRetry={() => retry(id)} onOlder={!item && older && !older.disabled ? loadOlder : undefined} onBack={() => select(null)}
          title={offline ? 'Can’t open this session yet' : item ? 'This session is no longer on the gateway' : 'This session isn’t in the current list'}
          note={offline ?? listError ?? undefined}>
          <SessionDraft key={id} gateway={gateway} id={id} />
        </SessionPlaceholder>
      )
    }
    return (
      <main className="h-full min-w-0 flex-1 bg-pane" aria-label={item?.title ?? 'Sessions'}>
        <SessionPane row={item} phone={phone} onNewTab={newSession} onCloseTab={item && tabIds.length > 1 ? () => closeTab(item.id) : undefined}
          tabs={phone && item && tabRows.length > 1 && <SessionTabCount rows={tabRows} current={item.id} onSelect={select} onClose={closeTab} onNew={newSession} />} onBack={() => select(null)} onNew={newSession}
          start={<NewSession gateway={gateway} phone={phone} recent={recent} problem={createError} onEdit={() => setDismissed(true)} onStart={start} onSelect={select} onOpenTab={openTab} />}
          onRename={(title) => item && workspace.change(item.id, { title })}
          onPin={(pinned) => item && workspace.change(item.id, { pinned })}
          onArchive={() => item && archive(item.id, !item.archived)}
          duplicate={item && duplicate(item)} handOff={item && handOff(item)}>
          {item && (
            <SessionBranch key={item.id} gateway={gateway} row={item} onBranch={branch}>
              <div className="flex h-full min-h-0 flex-col">
                <SessionDraftConflict gateway={gateway} id={item.id} />
                <div className="min-h-0 flex-1">
                  <ThreadPane gatewayId={gateway.id} contactId={sessionContact(item.id)} />
                </div>
              </div>
            </SessionBranch>
          )}
        </SessionPane>
      </main>
    )
  }
  // The frame stays as the strip comes and goes, so the conversation under it is never built again.
  const pane = (id: string | null) => {
    const blank = blankPage && id === null
    return (
      <div className="flex h-full min-w-0 flex-1 flex-col">
        {!phone && tabRows.length + (blank ? 1 : 0) > 1 && <SessionTabStrip rows={tabRows} current={id} blank={blank} onSelect={select} onClose={closeTab} onNew={newSession} onCloseBlank={closeBlank} />}
        <div className="flex min-h-0 flex-1">{conversation(id)}</div>
        {finding && finding.id === id && <SessionFindRequest contactId={sessionContact(finding.id)} query={finding.query} onDone={() => setFinding(null)} />}
      </div>
    )
  }
  return <ShellPages isPhone={phone} open={selected ?? (phone && blankPage ? newPage : null)} list={list} sidebar={list} sidebarWidth={size.width} render={(key) => pane(key || null)} empty={pane(null)} onBack={() => select(null)} />
}
