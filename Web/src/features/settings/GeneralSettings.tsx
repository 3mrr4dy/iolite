/**
 * Port of UsualUI/Settings/SettingsView.swift's `GeneralSettings` and its General page: the view,
 * appearance, how chats show and send, push to talk, the Bots you've hidden, a Bot's browser, and the web's own: installing
 * iolite as an app. Kept per browser.
 *
 * Not on the web: Zoom (the browser's own zoom does it, ⌘+ and ⌘−), iPhone's chat text size (the
 * browser's text size), Launch at Login and the Quick Message shortcut recorder (docs/agents/web.md
 * › Not on the web).
 */
import { desktop } from '@/desktop'
import { useMacAccess } from './macAccess'
import { Switch } from '@/components/ui/switch'
import { useState } from 'react'
import { Button } from '@/components/ui/button'
import { ConnectPhoneSection } from '@/features/connectPhone/ConnectPhone'
import { HiddenBotsSettings } from '@/features/profile/HiddenBots'
import { BrowserSettings } from '@/features/screen/BrowserSettings'
import { isAppleKeyboard } from '@/features/shell/keyboard'
import { useIsPhone } from '@/features/shell/navigation'
import { installPrompt } from '@/features/notifications/pwa'
import { AboutSection } from '@/features/settings/About'
import { DraftSyncSettings } from '@/features/settings/DraftSyncSettings'
import { PushToTalkSettings } from '@/features/settings/PushToTalkSettings'
import { ViewChoice } from '@/features/settings/ViewChoice'
import { useChatPreferences } from '@/features/settings/chatPreferences'
import { SettingsActions, SettingsNote, SettingsPicker, SettingsSection, SettingsToggle } from '@/features/settings/parts'
import { PauseAllSection } from '@/features/pause/Pausing'
import { workspaceOf } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useModel } from '@/model/observable'
import { useActiveGateway } from '@/model/react'
import { type Appearance, appearance, setAppearance } from '@/theme/appearance'

export function GeneralSettings() {
  const isPhone = useIsPhone()
  const gateway = useActiveGateway()
  return (
    <div className="flex flex-col gap-6">
      <SettingsSection title="View">
        <ViewChoice />
      </SettingsSection>
      {desktop && <QuickMessageSection />}
      <ConnectPhoneSection demo={gateway?.isDemo} />
      <AppearanceSection />
      <ChatSection showsSendKey={!isPhone} />
      <SessionsSection isPhone={isPhone} />
      {!isPhone && <PushToTalkSettings />}
      {gateway && <HiddenBotsSettings />}
      {gateway && <PauseAllSection gateway={gateway} />}
      <BrowserSettings />
      <InstallSection />
      {/* On a phone About is at the end of the Settings list, as on iPhone. */}
      {!isPhone && <AboutSection />}
    </div>
  )
}

function QuickMessageSection() {
  const { state, error, refresh } = useMacAccess()
  return (
    <SettingsSection title="Quick Message">
      <div className="flex min-h-11 items-center gap-3 px-3.5 py-2.5">
        <div className="min-w-0 flex-1">
          <label htmlFor="quick-message-hotkey" className="text-sm text-ink">Global keyboard shortcut</label>
          <p id="quick-message-note" className="text-xs text-secondary-ink">Start a message from any app while iolite is running.</p>
        </div>
        {state?.shortcut && <kbd className="rounded-md border border-border bg-pane px-2 py-0.5 font-sans text-xs text-ink">{state.shortcut}</kbd>}
        {error ? <Button size="sm" variant="outline" onClick={refresh}>Retry</Button> : (
          <Switch id="quick-message-hotkey" aria-describedby="quick-message-note" data-mac-access={state?.shortcut ? 'shortcutOff' : 'shortcutOn'} disabled={!state} checked={Boolean(state?.shortcut)} />
        )}
      </div>
    </SettingsSection>
  )
}

function AppearanceSection() {
  const preferences = useChatPreferences()
  const [choice, setChoice] = useState<Appearance>(appearance)
  return (
    <SettingsSection title="Appearance" footer={desktop ? "Use the View menu to zoom in or out." : "To make everything bigger or smaller, use your browser’s zoom."}>
      <SettingsPicker
        label="Theme"
        value={choice}
        onChange={(value) => {
          setAppearance(value as Appearance)
          setChoice(value as Appearance)
        }}
        choices={[
          { value: 'system', label: 'Follow System' },
          { value: 'light', label: 'Light' },
          { value: 'dark', label: 'Dark' }
        ]}
      />
      <SettingsToggle
        label="Reduce motion"
        note="If your device already asks for less motion, that applies either way."
        checked={preferences.reducedMotion}
        onChange={(on) => preferences.set('reducedMotion', on)}
      />
    </SettingsSection>
  )
}

function ChatSection({ showsSendKey }: { showsSendKey: boolean }) {
  const preferences = useChatPreferences()
  const command = isAppleKeyboard() ? '⌘Return' : 'Ctrl+Return'
  return (
    <SettingsSection
      title="Chat"
      footer={showsSendKey ? 'Shift-Return always adds a new line.' : undefined}
    >
      <SettingsToggle label="Show Bot replies as they’re written" checked={preferences.streamBotReplies} onChange={(on) => preferences.set('streamBotReplies', on)} />
      <SettingsToggle label="Show routine results in full" note="When off, each one is a line you click to read." checked={preferences.showsRoutineResults} onChange={(on) => preferences.set('showsRoutineResults', on)} />
      <SettingsToggle label="Show link previews" note="The iolite server fetches them, so the sites linked to see its address." checked={preferences.showsLinkPreviews} onChange={(on) => preferences.set('showsLinkPreviews', on)} />
      {showsSendKey && (
        <SettingsPicker
          label="Send messages with"
          value={preferences.commandReturnToSend ? 'command' : 'return'}
          onChange={(value) => preferences.set('commandReturnToSend', value === 'command')}
          choices={[
            { value: 'return', label: 'Return' },
            { value: 'command', label: command }
          ]}
        />
      )}
    </SettingsSection>
  )
}

function SessionSync({ gateway }: { gateway: GatewayModel }) {
  const { sync } = useModel(workspaceOf(gateway))
  return (
    <>
      <SettingsToggle
        label="Sync session names, pins and archive"
        note="Keeps names you’ve edited, pins and archived sessions the same wherever this account uses your private server. Messages and drafts aren’t part of it. Turning it off stops syncing in this browser."
        checked={sync.enabled}
        onChange={(on) => sync.setEnabled(on)}
      />
      {sync.problem && (
        <div className="flex flex-col items-start gap-2 px-3.5 py-2.5">
          <p role="alert" className="text-[13px] leading-snug text-danger">
            {sync.problem}
          </p>
          <Button type="button" variant="outline" size="sm" disabled={sync.busy} onClick={() => void sync.refresh()}>
            {sync.busy ? 'Trying…' : 'Retry'}
          </Button>
        </div>
      )}
    </>
  )
}

function SessionsSection({ isPhone }: { isPhone: boolean }) {
  const gateway = useActiveGateway()
  const preferences = useChatPreferences()
  return (
    <SettingsSection title="Sessions">
      <SettingsToggle
        label="Show replies instantly"
        note="Text appears as soon as it arrives, instead of flowing in smoothly."
        checked={preferences.instantSessionStream}
        onChange={(on) => preferences.set('instantSessionStream', on)}
      />
      {gateway && !gateway.isDemo && <SessionSync gateway={gateway} />}
      {gateway && !gateway.isDemo && <DraftSyncSettings gateway={gateway} />}
      {/* A phone's column is already the whole width. */}
      {!isPhone && <SettingsToggle label="Wider reading column" note="Fits more on each line in a large window." checked={preferences.wideSessions} onChange={(on) => preferences.set('wideSessions', on)} />}
    </SettingsSection>
  )
}

/** Install as an app, where the browser offers it; on iPhone and iPad, how to add it to the Home Screen. */
function InstallSection() {
  const prompt = useModel(installPrompt)
  if (prompt.installed) return null
  if (!prompt.canPrompt && !prompt.needsHomeScreen) return null
  return (
    <SettingsSection
      title="App"
      footer="As an app, iolite opens in its own window, shows the unread count on its icon and starts even when the server can’t be reached, with the chats this browser kept."
    >
      {prompt.canPrompt ? (
        <SettingsActions>
          <Button type="button" size="sm" onClick={() => void prompt.install()}>
            Install iolite
          </Button>
        </SettingsActions>
      ) : (
        <SettingsNote tone="ink">In Safari, tap Share, then Add to Home Screen. Open iolite from your Home Screen to get notifications.</SettingsNote>
      )}
    </SettingsSection>
  )
}
