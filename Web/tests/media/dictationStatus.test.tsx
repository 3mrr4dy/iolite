// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { MessageBox } from '@/features/composer/MessageBox'
import { ChatPreferences, chatPreferences } from '@/features/settings/chatPreferences'
import { VoiceSettings } from '@/features/voice/VoiceSettings'
import { Drafts } from '@/model/drafts'
import { dictationStatus } from '@/model/voice/dictationStatus'
import { Microphone } from '@/model/voice/microphone'
import { fakeHTTP } from './fakes'
import { socketFactory } from './fakeSocket'
import { GatewayTranscriber } from '@/model/voice/transcription'

const path = 'GET /api/plugins/usual-bot/dictation-status?profile='
const gateway = {
  id: 'one',
  drafts: new Drafts(null),
  http: fakeHTTP({}),
  onlineLink: true,
  contact: (id: string) => ({ id, kind: 'agent', details: { profile: id === 'other' ? 'renewals' : 'default' } })
}
vi.mock('@/model/react', async (original) => ({ ...(await original<object>()), useGateway: () => gateway }))
vi.mock('@/model/voice/services', () => ({
  voiceServices: () => ({ transcriber: new GatewayTranscriber({ gatewayId: gateway.id, http: () => null, makeSocket: socketFactory() }) })
}))
vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener() {}, removeEventListener() {} })) as never
})

let root: Root
let host: HTMLElement
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  vi.stubGlobal('AudioWorkletNode', class {})
  vi.stubGlobal('MediaRecorder', class {})
  Object.defineProperty(navigator, 'mediaDevices', { configurable: true, value: { getUserMedia: vi.fn() } })
  gateway.http = fakeHTTP({ [path + 'default']: () => ({ ready: true }), [path + 'renewals']: () => ({ ready: false }) })
  gateway.onlineLink = true
  host = document.body.appendChild(document.createElement('div'))
  root = createRoot(host)
})
afterEach(() => {
  act(() => root.unmount())
  host.remove()
  localStorage.clear()
  Reflect.deleteProperty(navigator, 'mediaDevices')
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

const mic = () => host.querySelector<HTMLButtonElement>('button[aria-label="Dictate through your gateway"]')
const draw = (conversation: string) => act(async () => {
  root.render(
    <TooltipProvider>
      <MessageBox
        conversation={conversation} gatewayId="one" text="" onText={() => undefined} placeholder="Message"
        isRunning={false} canSend cantSend={null} stopLabel="Stop" accent={null} quotes={[]} onQuotes={() => undefined}
        transcriptionContactId={conversation === 'workspace:new' ? 'bot' : conversation}
        send={() => undefined} stop={() => undefined} focusRequests={0} phone={false}
      />
      <VoiceSettings />
    </TooltipProvider>
  )
})

it('shows only verified speech input, sharing one check across bots, new and existing sessions', async () => {
  let complete!: (value: unknown) => void
  const pending = new Promise((resolve) => { complete = resolve })
  gateway.http = fakeHTTP({ [path + 'default']: () => pending, [path + 'renewals']: () => ({ ready: false }) })
  await draw('workspace:new')
  expect(mic()).toBeNull()
  await draw('other')
  await act(async () => complete({ ready: true }))
  expect(mic()).toBeNull()
  for (const id of ['bot', 'session:123', 'workspace:new']) {
    await draw(id)
    expect(mic()).not.toBeNull()
  }
  expect(gateway.http.calls).toEqual([path + 'default', path + 'renewals'])
  expect(navigator.mediaDevices.getUserMedia).not.toHaveBeenCalled()
  gateway.onlineLink = false
  await draw('bot')
  expect(mic()).toBeNull()
})

it('keeps the hide switch across launches without probing a hidden microphone', async () => {
  await draw('bot')
  expect(mic()).not.toBeNull()
  const toggle = host.querySelector<HTMLButtonElement>('button[role="switch"]')!
  await act(async () => toggle.click())
  expect(mic()).toBeNull()
  expect(new ChatPreferences().showMicrophone).toBe(false)
  await draw('other')
  expect(gateway.http.calls).toEqual([path + 'default'])
  await act(async () => toggle.click())
  expect(mic()).toBeNull()
  await draw('workspace:new')
  expect(mic()).not.toBeNull()
})

it('keeps Stop and Cancel available for an active recording until it finishes', async () => {
  const close = vi.fn()
  vi.spyOn(Microphone, 'open').mockResolvedValue({ close } as unknown as Microphone)
  await draw('session:321')
  await act(async () => mic()!.click())
  await act(async () => chatPreferences.set('showMicrophone', false))
  expect(close).not.toHaveBeenCalled()
  expect(host.querySelector('button[aria-label="Stop dictation"]')).not.toBeNull()
  await act(async () => host.querySelector<HTMLButtonElement>('button[aria-label="Cancel dictation"]')!.click())
  expect(close).toHaveBeenCalledOnce()
  expect(mic()).toBeNull()
})

it('fails closed for unknown responses and expired capability, and deduplicates concurrent probes', async () => {
  const http = fakeHTTP({ [path + 'default']: () => ({ ready: 'true' }) })
  const status = dictationStatus(http, 'default')
  await Promise.all([status.refresh(), status.refresh()])
  expect(status.ready).toBe(false)
  expect(http.calls).toHaveLength(1)
  let configured = true
  gateway.http = fakeHTTP({ [path + 'default']: () => ({ ready: configured }) })
  await draw('bot')
  expect(mic()).not.toBeNull()
  configured = false
  vi.spyOn(Date, 'now').mockReturnValue(Date.now() + 120_000)
  await act(async () => { window.dispatchEvent(new Event('focus')) })
  expect(mic()).toBeNull()
  expect(gateway.http.calls).toHaveLength(2)
  const missingRoute = dictationStatus(fakeHTTP({}), null)
  await missingRoute.refresh()
  expect(missingRoute.ready).toBe(false)
})
