/**
 * Mac access in the signed desktop client. The live policy is owned by Desktop/MacPolicy.swift.
 *
 * This page only shows the policy. Each control carries `data-mac-access`, and the Mac app acts on
 * trusted clicks and changes from outside the page, so no script here can grant access. A control
 * that is already chosen carries none: choosing it again would cancel a request under way.
 */
import { AppWindow, MousePointer2, ChevronRight, ChevronDown, FilePen, FileSearch, Folder, Info, type LucideIcon, Monitor, Terminal, UserRound, X } from 'lucide-react'
import { type ReactNode, useId, useState } from 'react'
import { Button } from '@/components/ui/button'
import { Switch } from '@/components/ui/switch'
import { type MacComputerUse, useMacAccess } from '@/features/settings/macAccess'
import { SettingsActions, SettingsNote, SettingsRow, SettingsSection } from '@/features/settings/parts'
import { SettingsSkeleton } from '@/features/settings/SettingsSkeleton'
import { cn } from '@/lib/utils'

type MacAccess = NonNullable<ReturnType<typeof useMacAccess>['state']>
type MacDecision = MacAccess['decision']
type MacKind = keyof MacAccess['overrides']

const decisions: { value: MacDecision; label: string }[] = [
  { value: 'ask', label: 'Ask every time' },
  { value: 'allow', label: 'Always allow' },
  { value: 'deny', label: 'Never allow' }
]

const shortDecision: Record<MacDecision, string> = { ask: 'Ask', allow: 'Allow', deny: 'Block' }

const kinds: { kind: MacKind; label: string; icon: LucideIcon; needsFolder?: boolean; changes?: boolean }[] = [
  { kind: 'system', label: 'System information', icon: Info },
  { kind: 'read', label: 'Read and search files', icon: FileSearch, needsFolder: true },
  { kind: 'write', label: 'Create and replace files', icon: FilePen, needsFolder: true, changes: true },
  { kind: 'command', label: 'Run commands', icon: Terminal, needsFolder: true, changes: true },
  { kind: 'application', label: 'Open and check apps', icon: AppWindow, changes: true },
  { kind: 'window', label: 'Control app windows', icon: MousePointer2 }
]

const computerUseModes: { mode: MacComputerUse; label: string; detail: string }[] = [
  { mode: 'off', label: 'Off', detail: 'Bots can’t open apps or work in their windows.' },
  { mode: 'foreground', label: 'Foreground', detail: 'Bots bring an app to the front to work in it.' },
  { mode: 'background', label: 'Background', detail: 'Apps stay behind your work. If an action needs the front, allow it once, for this task, or always for that app.' }
]

/** The policy changes in the Mac app, which sends the new state back. */
const changedByMac = () => {}

export function MacAccessSettings() {
  const { state, error, refresh } = useMacAccess()
  return (
    <div className="@container flex flex-col gap-6" aria-busy={state ? state.busy : !error}>
      {error && (
        <SettingsSection title={state ? 'Couldn’t update' : 'Couldn’t load Mac access'}>
          <SettingsNote role="alert" tone="danger">
            {error}
          </SettingsNote>
          <SettingsActions>
            <Button type="button" variant="outline" size="sm" onClick={refresh}>
              Try Again
            </Button>
          </SettingsActions>
        </SettingsSection>
      )}
      {!state && !error && (
        <SettingsSection title="Connection">
          <SettingsSkeleton label="Loading Mac access" />
        </SettingsSection>
      )}
      {state && !state.paired && <Unpaired refresh={refresh} />}
      {state?.paired && <Access state={state} refresh={refresh} />}
    </div>
  )
}

function Unpaired({ refresh }: { refresh: () => void }) {
  return (
    <SettingsSection title="Connection" footer="Nothing on this Mac is shared until it’s paired.">
      <div className="flex items-center gap-3 px-3.5 py-3.5">
        <Tile icon={Monitor} />
        <Words title="This Mac isn’t paired" detail="Pair it with your Hermes to choose what your Bots can do here. Once it’s paired, quit and reopen iolite." />
      </div>
      <SettingsActions>
        <Button type="button" variant="outline" size="sm" onClick={refresh}>
          Check Again
        </Button>
      </SettingsActions>
    </SettingsSection>
  )
}

function Access({ state, refresh }: { state: MacAccess; refresh: () => void }) {
  const id = useId()
  const [expanded, setExpanded] = useState(false)
  const blocked = state.decision === 'deny'
  const saved = state.commandCount + state.apps.length + Object.keys(state.overrides).length
  const reviews = !blocked && state.preview
  const exceptions = [
    !blocked && saved > 0 && (saved === 1 ? '1 custom rule' : saved + ' custom rules'),
    state.decision === 'allow' && state.reviewChanges && 'Ask before changes',
    reviews && 'Review results'
  ].filter(Boolean).join(' · ')
  const status = !state.enabled ? 'Off' : state.connected ? 'Connected to Hermes' : state.checking ? 'Connecting…' : 'Hermes is offline'
  return (
    <div className="flex flex-col gap-4">
      <div className="divide-y divide-border rounded-[15px] border border-border bg-surface dark:border-0">
        <div className="flex items-center gap-3 px-4 py-4">
          <Tile icon={Monitor} on={state.enabled} />
          <div className="min-w-0 flex-1">
            <div className="text-sm font-medium" id={id}>Let Bots use this Mac</div>
            <div id={id + '-status'} role="status" className="mt-0.5 flex items-center gap-1.5 text-xs text-secondary-ink">
              <span aria-hidden="true" className={cn('size-2 rounded-full', !state.enabled ? 'bg-switch-off' : state.connected ? 'bg-online' : 'bg-update-dot')} />
              {status}
              {state.enabled && !state.connected && !state.checking && <Button variant="link" size="sm" onClick={refresh}>Retry</Button>}
            </div>
          </div>
          <Switch checked={state.enabled} data-mac-access={state.enabled ? 'disable' : 'enable'} aria-labelledby={id} aria-describedby={id + '-status'} />
        </div>
        {state.enabled && (
          <>
            <div className="flex flex-col gap-3 px-4 py-3.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span className="text-sm" id={id + '-scope'}>Access</span>
                <div role="group" aria-labelledby={id + '-scope'} className="inline-flex max-w-full gap-0.5 rounded-lg bg-ink/6 p-0.5">
                  <SegmentButton icon={Folder} action="project" label="Project folder" selected={!state.account} />
                  <SegmentButton icon={UserRound} action="account" label="Mac account" selected={state.account} />
                </div>
              </div>
              {state.account ? (
                <p className="text-[13px] leading-snug text-secondary-ink">Commands can change your files and use your network and SSH.</p>
              ) : (
                <Project state={state} />
              )}
            </div>
            <div className="flex min-h-14 flex-wrap items-center justify-between gap-2 px-4 py-3">
              <label htmlFor={id + '-default'} className="text-sm">Default permission</label>
              <DecisionPicker id={id + '-default'} action="decision" value={state.decision} />
            </div>
            {state.account && state.computerUse && <ComputerUse mode={state.computerUse} state={state} />}
            {state.account && !blocked && state.computerUse !== 'off' && state.overrides.window !== 'deny' && (
              <div className="flex flex-col gap-2 px-4 py-3">
                <div className="flex items-center justify-between gap-2">
                  <span className="text-sm">macOS permissions</span>
                  <Button type="button" variant="link" size="sm" onClick={refresh}>Check again</Button>
                </div>
                <div className="flex flex-wrap items-center justify-between gap-2 text-[13px]">
                  <span>Window control</span>
                  {state.accessibility ? <span className="text-secondary-ink">Accessibility is on</span> : (
                    <Button type="button" variant="outline" size="sm" data-mac-access="accessibility">Open Accessibility</Button>
                  )}
                </div>
                <div className="flex flex-wrap items-center justify-between gap-2 text-[13px]">
                  <span>Window screenshots</span>
                  {state.screenCapture ? <span className="text-secondary-ink">Screen Recording is on</span> : (
                    <Button type="button" variant="outline" size="sm" data-mac-access="screenCapture">Allow screenshots</Button>
                  )}
                </div>
                {!state.accessibility && state.screenCapture && (
                  <p className="text-xs text-secondary-ink">You can preview and share a single window. Allow Accessibility to click or type in other apps.</p>
                )}
              </div>
            )}
          </>
        )}
      </div>
      {state.enabled && (
        <div>
          <button type="button" className="flex min-h-10 w-full cursor-pointer items-center gap-2 rounded-lg px-3 text-start text-sm outline-none hover:bg-bubble focus-visible:ring-2 focus-visible:ring-ring"
            aria-expanded={expanded} aria-controls={id + '-advanced'} onClick={() => setExpanded(!expanded)}>
            <ChevronRight className={cn('size-4 shrink-0 text-secondary-ink motion-safe:transition-transform', expanded && 'rotate-90')} aria-hidden="true" />
            <span>Advanced</span>
            {exceptions && <span className="ms-auto text-end text-xs text-secondary-ink">{exceptions}</span>}
          </button>
          <div id={id + '-advanced'} hidden={!expanded}>
            {expanded && (
              <div className="flex flex-col gap-5 pt-3">
                <SettingsSection title="Review">
                  <MacToggle label="Ask before changes" note="Review writes, commands and app actions unless a rule overrides this." checked={state.reviewChanges} action={state.reviewChanges ? 'reviewOff' : 'reviewOn'} disabled={blocked} />
                  <MacToggle label="Review results" note="Check what goes back to the chat. This won’t undo an action." checked={state.preview} action={state.preview ? 'previewOff' : 'previewOn'} disabled={blocked} />
                </SettingsSection>
                <Rules state={state} />
                <SavedDecisions state={state} />
                <Button type="button" variant="ghost" size="sm" data-mac-access="reset" className="self-start text-danger">Reset Mac access…</Button>
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  )
}

/** What Bots may do in app windows. Commands are a separate permission, so Off here doesn't stop them. */
function ComputerUse({ mode, state }: { mode: MacComputerUse; state: MacAccess }) {
  const id = useId()
  const blocked = state.decision === 'deny'
  const detail = blocked
    ? 'Never allow blocks Computer Use.'
    : mode !== 'off' && state.overrides.window === 'deny'
      ? 'Your rule for app windows blocks window control. Change it in Advanced.'
      : computerUseModes.find((item) => item.mode === mode)?.detail
  return (
    <div className="flex flex-col gap-2 px-4 py-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="text-sm" id={id}>Computer Use</span>
        <div role="group" aria-labelledby={id} aria-describedby={id + '-detail'} className="inline-flex max-w-full gap-0.5 rounded-lg bg-ink/6 p-0.5">
          {computerUseModes.map((item) => (
            <SegmentButton key={item.mode} action="computerUse" value={item.mode} label={item.label} selected={item.mode === mode} disabled={blocked} />
          ))}
        </div>
      </div>
      <p id={id + '-detail'} role="status" className="text-[13px] leading-snug text-secondary-ink">
        {detail}{!blocked && ' Commands have their own rules and can still open apps.'}
      </p>
    </div>
  )
}

function SegmentButton({ icon: Icon, action, value, label, selected, disabled }: {
  icon?: LucideIcon
  action: 'project' | 'account' | 'computerUse'
  value?: MacComputerUse
  label: string
  selected: boolean
  disabled?: boolean
}) {
  return (
    <button type="button" aria-pressed={selected} disabled={disabled} data-mac-access={selected ? undefined : action} data-mac-key={value} className={cn(
      'flex min-h-8 items-center justify-center gap-1.5 rounded-[10px] px-3 py-1 text-[13px] leading-tight outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring disabled:cursor-default disabled:opacity-60',
      selected ? 'cursor-default bg-segment font-medium shadow-xs' : 'cursor-pointer text-secondary-ink hover:text-ink'
    )}>
      {Icon && <Icon aria-hidden="true" className={cn('size-4 shrink-0 @max-[315px]:hidden', selected && 'text-new-line')} strokeWidth={1.75} />}
      {label}
    </button>
  )
}

function Project({ state }: { state: MacAccess }) {
  return (
    <>
      <div className="flex flex-wrap items-center gap-2">
        <div className="min-w-[110px] flex-1 text-[13px] text-secondary-ink">
          {state.folder ? (
            <>
              <div className="truncate font-medium text-ink" dir="auto" title={state.folder}>{state.folder}</div>
              <span className="text-xs">{state.remembered ? 'Remembered on this Mac' : 'Until you quit'}</span>
            </>
          ) : 'Limit files and commands to one folder.'}
        </div>
        {state.folder && <Button type="button" variant="ghost" size="sm" data-mac-access="forget">Forget</Button>}
        <Button type="button" variant="outline" size="sm" data-mac-access="choose">{state.folder ? 'Change…' : 'Choose Folder…'}</Button>
      </div>
      {state.warning && <p role="status" className="text-[13px] text-needs-you-ink">{state.warning}</p>}
    </>
  )
}

function DecisionPicker({ id, action, value, disabled, fallback }: {
  id: string
  action: 'decision' | `kind:${MacKind}`
  value: MacDecision | 'default'
  disabled?: boolean
  fallback?: MacDecision
}) {
  return (
    <span className="relative w-[156px] max-w-full shrink-0">
      <select id={id} data-mac-access={action} value={value} onChange={changedByMac} disabled={disabled}
        className="h-8 w-full cursor-pointer appearance-none truncate rounded-lg border border-input bg-surface ps-3 pe-8 text-[13px] text-ink outline-none hover:bg-selection focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 disabled:cursor-default disabled:hover:bg-surface">
        {fallback && <option value="default">Default · {shortDecision[fallback]}</option>}
        {decisions.map(({ value, label }) => <option key={value} value={value}>{label}</option>)}
      </select>
      <ChevronDown aria-hidden="true" className="pointer-events-none absolute end-2.5 top-1/2 size-4 -translate-y-1/2 text-secondary-ink" />
    </span>
  )
}

/** `SettingsToggle` for the Mac app: the words aren't a `label`, so only a click on the switch itself changes it. */
function MacToggle({ label, note, checked, action, disabled }: { label: string; note: string; checked: boolean; action: string; disabled: boolean }) {
  const id = useId()
  return (
    <div className={cn('flex min-h-11 items-center gap-3 px-3.5 py-2 text-[14px] text-ink', disabled && 'opacity-60')}>
      <div className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span id={id}>{label}</span>
        <span id={`${id}-note`} className="text-[12px] leading-snug text-secondary-ink">
          {note}
        </span>
      </div>
      <Switch checked={checked} disabled={disabled} data-mac-access={action} aria-labelledby={id} aria-describedby={`${id}-note`} />
    </div>
  )
}

function Rules({ state }: { state: MacAccess }) {
  const blocked = state.decision === 'deny'
  const needsFolder = !state.account && state.folder === null
  const footer = blocked
    ? 'Never allow blocks every request, including saved decisions.'
    : needsFolder
      ? 'Choose a project folder to set the rules for files and commands.'
      : state.account
        ? 'Individual rules override the default. Allowed commands can access files independently of file rules.'
        : 'Individual rules override the default permission.'
  return (
    <SettingsSection title="Rules for each action" footer={footer}>
      {kinds.filter((item) => item.kind !== 'window' || state.account).map((item) => (
        <Rule key={item.kind} {...item} state={state} disabled={blocked || (needsFolder && !!item.needsFolder)} />
      ))}
    </SettingsSection>
  )
}

function Rule({ kind, label, icon: Icon, changes, state, disabled }: (typeof kinds)[number] & { state: MacAccess; disabled: boolean }) {
  const id = useId()
  const reviewWindow = kind === 'window' && state.reviewChanges && state.decision === 'allow'
  const fallback = state.decision !== 'deny' && state.reviewChanges && changes ? 'ask' : state.decision
  return (
    <SettingsRow
      className={disabled ? 'opacity-60' : undefined}
      label={
        <span className="flex items-center gap-3">
          <Icon aria-hidden="true" strokeWidth={1.75} className="size-[18px] shrink-0 text-new-line" />
          <label htmlFor={id} className="min-w-0">
            {label}
            {reviewWindow && !state.overrides.window && (
              <span className="block text-xs text-secondary-ink">Ask before pressing controls or entering text.</span>
            )}
          </label>
        </span>
      }
    >
      <DecisionPicker id={id} action={`kind:${kind}`} value={state.overrides[kind] ?? 'default'} disabled={disabled} fallback={fallback} />
    </SettingsRow>
  )
}

const appActions: Record<string, string> = { foreground: 'Allow foreground when needed', status: 'Check', open: 'Open', activate: 'Bring forward', inspect: 'Read window', press: 'Press controls', set_text: 'Fill text fields', click: 'Click', double_click: 'Double-click', right_click: 'Right-click', drag: 'Drag', scroll: 'Scroll', move: 'Move pointer', screenshot: 'Window screenshot', read_screen: 'Read text on screen', type: 'Type', key: 'Key or shortcut' }

/** A saved app decision's key is what was asked and the app's identifier: `open com.apple.Safari`. */
function appWords(key: string): { action: string; app: string } {
  const space = key.indexOf(' ')
  const action = appActions[key.slice(0, space)]
  return action ? { action, app: key.slice(space + 1) } : { action: 'App', app: key }
}

function SavedDecisions({ state }: { state: MacAccess }) {
  if (state.apps.length === 0 && state.commandCount === 0) return null
  return (
    <SettingsSection title="Saved decisions" footer="What you chose to remember when a Bot asked. Remove one to go back to your rules.">
      {state.apps.map(({ key, decision }) => {
        const { action, app } = appWords(key)
        const saved = decisions.find(({ value }) => value === decision)?.label
        return (
          <div key={key} className="flex min-h-11 items-center gap-3 px-3.5 py-2">
            <AppWindow aria-hidden="true" strokeWidth={1.75} className="size-[18px] shrink-0 text-secondary-ink" />
            <Words title={app} detail={`${action} · ${saved}`} />
            <Button type="button" variant="ghost" size="icon-sm" data-mac-access="removeApp" data-mac-key={key} aria-label={`Remove decision: ${action} ${app}`} title="Remove" className="text-secondary-ink">
              <X aria-hidden="true" />
            </Button>
          </div>
        )
      })}
      {state.commandCount > 0 && (
        <div className="flex min-h-11 items-center gap-3 px-3.5 py-2">
          <Terminal aria-hidden="true" strokeWidth={1.75} className="size-[18px] shrink-0 text-secondary-ink" />
          <Words title={state.commandCount === 1 ? '1 command' : `${state.commandCount} commands`} detail="Each covers one exact command." />
          <Button type="button" variant="outline" size="sm" data-mac-access="clearCommands" aria-label="Clear saved command decisions">
            Clear
          </Button>
        </div>
      )}
    </SettingsSection>
  )
}

function Tile({ icon: Icon, on = false }: { icon: LucideIcon; on?: boolean }) {
  return (
    <span aria-hidden="true" className={cn('grid size-10 shrink-0 place-items-center rounded-lg', on ? 'bg-selection text-new-line' : 'bg-ink/6 text-secondary-ink')}>
      <Icon className="size-5" strokeWidth={1.75} />
    </span>
  )
}

function Words({ title, detail }: { title: string; detail: ReactNode }) {
  return (
    <div className="flex min-w-0 flex-1 flex-col gap-0.5">
      <span className="text-[14px] text-ink [overflow-wrap:anywhere]">{title}</span>
      <span className="text-[12px] leading-snug text-secondary-ink">{detail}</span>
    </div>
  )
}
