/**
 * Port of UsualUI/Screen/ScreenView.swift's `BotScreenWindow` and BrowserView.swift's
 * `BotBrowserWindow`: a Bot's computer or browser, for the place the shell gives it (a panel beside
 * the chat on a wide window, the whole page on a phone). The models live in `mediaHub`, so closing
 * this and opening it again picks the same one up.
 */
import { type ComponentProps, useEffect, useMemo } from 'react'
import { deferredProblem, deferredView } from '@/components/deferredView'
import { BrowserView } from '@/features/screen/BrowserView'
import type { ComputerView as ComputerViewType } from '@/features/screen/ComputerView'
import { Failed, ScreenBar, Stage, Working } from '@/features/screen/ScreenParts'
import { useModel } from '@/model/observable'
import { useApp, useGateway, useThread } from '@/model/react'
import { mediaHub } from '@/model/screen/mediaHub'
import { callThreadFor } from '@/model/voice/callThread'

/**
 * Loads noVNC with the view, not inside it: the view opens the socket, and noVNC has to be here to
 * hear the first thing the computer says on it.
 */
const ComputerView = deferredView<ComponentProps<typeof ComputerViewType>>(
  () => import('@/features/screen/ComputerView').then((module) => module.ComputerView),
  ({ failed, retry }, { onClose, isOnline }) => (
    <div className="flex h-full flex-col bg-window">
      <ScreenBar onClose={onClose} closeLabel="Close Computer" lines={[]}>
        <span className="flex-1" />
      </ScreenBar>
      <Stage overlay={failed ? <Failed message={isOnline ? deferredProblem : 'You’re offline. The computer opens when the gateway is back.'} onRetry={retry} disabled={!isOnline} /> : <Working text="Checking the computer…" />} />
    </div>
  )
)

export function BotScreen(props: { gatewayId: string; contactId: string; kind: 'computer' | 'browser'; onClose: () => void }) {
  const { gatewayId, contactId, kind, onClose } = props
  const app = useApp()
  const gateway = useGateway(gatewayId)
  const contact = gateway?.contact(contactId) ?? null
  const hub = mediaHub(app)
  // The hub keeps one model per Bot, so a new contact object for the same Bot gives the same model.
  const screen = useModel(useMemo(() => (gateway && contact && kind === 'computer' ? hub.screen(gateway, contact) : null), [hub, gateway, contact, kind]))
  const browser = useModel(useMemo(() => (gateway && contact && kind === 'browser' ? hub.browser(gateway, contact) : null), [hub, gateway, contact, kind]))
  const chat = useThread(contactId)
  const thread = chat ? callThreadFor(chat) : null
  const isOnline = gateway?.linkState.isOnline ?? false
  // Opened offline before its code was ever loaded, the computer comes up once the gateway is back.
  useEffect(() => {
    if (isOnline && kind === 'computer') ComputerView.preload()
  }, [isOnline, kind])

  if (!gateway || !contact) {
    return <p className="flex h-full items-center justify-center p-8 text-center text-[13px] text-secondary-ink">This Bot isn’t on the gateway anymore.</p>
  }
  return (
    <section aria-label={kind === 'computer' ? `${contact.name}’s Computer` : `${contact.name}’s Browser`} className="h-full min-h-0" data-slot="bot-screen">
      {screen && <ComputerView contact={contact} screen={screen} thread={thread} isOnline={isOnline} onClose={onClose} />}
      {browser && <BrowserView contact={contact} browser={browser} thread={thread} isOnline={isOnline} onClose={onClose} />}
    </section>
  )
}
