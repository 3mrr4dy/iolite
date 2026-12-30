import { Plug } from 'lucide-react'
import { useEffect, useState } from 'react'
import { useLocation, useNavigate } from 'react-router'
import { Button } from '@/components/ui/button'
import { SheetForm, SheetSection } from '@/features/profile/SheetForm'
import type { ShellUI } from '@/features/shell/ShellContext'
import { settingsPath } from '@/features/shell/navigation'
import { type ConnectionState, readProfileConnections, readSessionTools } from '@/model/chat/sessionTools'
import { profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useModel } from '@/model/observable'

export function showSessionTools(shell: ShellUI, gateway: GatewayModel, id: string) {
  shell.showDialog(close => <SessionTools gateway={gateway} id={id} close={close} />)
}

const label = (name: string) => name.replaceAll('_', ' ').replace(/\b\w/g, letter => letter.toUpperCase())

const stateWords: Record<ConnectionState, string> = {
  connected: 'Connected',
  connecting: 'Connecting…',
  signIn: 'Sign-in needed',
  off: 'Off',
  failed: 'Couldn’t connect',
  disconnected: 'Not connected'
}

/** Reads once for each `key`. An answer for an earlier key (another profile, session or connection) is never shown. */
function useRead<T>(key: string | null, read: () => Promise<T>): T | 'error' | null {
  const [answer, setAnswer] = useState<{ key: string; value: T | 'error' } | null>(null)
  useEffect(() => {
    if (key === null) return
    let alive = true
    const settle = (value: T | 'error') => { if (alive) setAnswer({ key, value }) }
    void read().then(settle, () => settle('error'))
    return () => { alive = false }
    // `key` names everything `read` uses.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])
  return answer && answer.key === key ? answer.value : null
}

function SessionTools({ gateway, id, close }: { gateway: GatewayModel; id: string; close: () => void }) {
  useModel(gateway)
  const thread = useModel(gateway.existingThread(id))
  const [attempt, retry] = useState(0)
  const contact = gateway.contact(id)
  const profile = contact && profileOf(contact)
  const online = !!gateway.onlineLink
  const info = useRead(gateway.isDemo ? null : JSON.stringify([gateway.id, id, profile, thread?.sessionId, gateway.connection, online, attempt]), () => readSessionTools(gateway, id))

  return (
    <SheetForm title="Tools and profile" action={{ title: 'Done', perform: close }}>
      <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-sm">
        <dt className="text-secondary-ink">Profile</dt>
        <dd className="text-end font-medium wrap-anywhere"><bdi>{profile && (gateway.contacts.find(item => item.kind === 'agent' && profileOf(item) === profile)?.name ?? profile)}</bdi></dd>
        {info && info !== 'error' && <>
          {info.model && <><dt className="text-secondary-ink">Model</dt><dd className="text-end wrap-anywhere">{info.model}</dd></>}
          {info.approval && <><dt className="text-secondary-ink">Approval</dt><dd className="text-end">{label(info.approval)}</dd></>}
        </>}
      </dl>
      {gateway.isDemo ? <p className="text-sm text-secondary-ink">Demo chats have no live gateway. Open a connected chat to see its tools.</p>
        : info === 'error' ? <div role="alert" className="text-sm">Couldn’t read this chat’s tools. Check your connection. <button className="cursor-pointer font-medium underline" type="button" onClick={() => retry(n => n + 1)}>Try again</button></div>
        : !info ? <p role="status" className="text-sm text-secondary-ink">Checking this chat’s tools…</p>
        : <>
          {info.groups.length > 0 && <SheetSection title="Enabled toolsets" footer="Some tools load when needed. A connection may still require sign-in or approval.">
            <ul className="flex flex-wrap gap-1.5">{info.groups.map(name => <li key={name} title={name} className="rounded-full bg-ink/5 px-2.5 py-1 text-[13px] wrap-anywhere">{label(name)}</li>)}</ul>
          </SheetSection>}
          <details className="text-sm">
            <summary className="cursor-pointer font-medium">{info.count} {info.count === 1 ? 'tool' : 'tools'} loaded</summary>
            {info.loaded.length ? <ul className="mt-2 divide-y divide-border">{info.loaded.map(name => <li key={name} className="py-1.5 text-[13px] wrap-anywhere"><code>{name}</code></li>)}</ul> : <p className="py-1.5 text-secondary-ink">The gateway didn’t list individual tools.</p>}
          </details>
          {info.unavailable.length > 0 && <SheetSection title="Unavailable"><p className="text-sm wrap-anywhere">{info.unavailable.map(label).join(' · ')}</p></SheetSection>}
        </>}
      {!gateway.isDemo && profile && <Connections gateway={gateway} profile={profile} online={online} close={close} />}
    </SheetForm>
  )
}

function Connections({ gateway, profile, online, close }: { gateway: GatewayModel; profile: string; online: boolean; close: () => void }) {
  const navigate = useNavigate()
  const location = useLocation()
  const [attempt, refresh] = useState(0)
  const servers = useRead(JSON.stringify([gateway.id, profile, gateway.connection, online, attempt]), () => readProfileConnections(gateway, profile))
  // A session's own contact isn't in Settings: its profile's Bot is.
  const bot = gateway.contacts.find(item => item.kind === 'agent' && profileOf(item) === profile)
  const manage = (botId: string) => {
    close()
    const from = `${location.pathname}${location.search}`
    const inSettings = location.pathname.startsWith('/settings')
    void navigate(`${settingsPath('bots')}?${new URLSearchParams({ bot: botId, section: 'apps' })}`, { replace: inSettings, state: inSettings ? location.state : { from } })
  }
  return (
    <SheetSection title="Profile connections" footer="Connections belong to the profile. This chat’s toolsets and approvals still decide what it can use or change.">
      {servers === 'error' ? <p role="alert" className="text-sm">{online ? 'Couldn’t read this profile’s connections. Refresh to try again.' : 'The gateway is offline. Connections show here once it’s back.'}</p>
        : !servers ? <p role="status" className="text-sm text-secondary-ink">Checking connections…</p>
        : servers.length === 0 ? <p className="text-sm text-secondary-ink">No connections are set up for this profile.</p>
        : <ul className="divide-y divide-border">{servers.map(({ name, state, tools }, index) => (
          <li key={`${index}-${name}`} className="flex items-center gap-2 py-1.5 text-[13px]">
            <Plug aria-hidden="true" className="size-3.5 shrink-0 text-secondary-ink" />
            <bdi className="min-w-0 flex-1 text-start wrap-anywhere">{name}</bdi>
            <span className="shrink-0 text-end text-secondary-ink">{stateWords[state]}{state === 'connected' && tools !== undefined && ` · ${tools} ${tools === 1 ? 'tool' : 'tools'}`}</span>
          </li>
        ))}</ul>}
      <div className="flex flex-wrap gap-2">
        {bot && <Button type="button" variant="outline" size="sm" onClick={() => manage(bot.id)}>Manage Apps</Button>}
        {/* Stays on while checking, so it keeps keyboard focus. */}
        <Button type="button" variant="ghost" size="sm" onClick={() => servers && refresh(n => n + 1)}>Refresh</Button>
      </div>
    </SheetSection>
  )
}
