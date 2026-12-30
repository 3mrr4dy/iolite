// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { DictationButton } from '@/features/voice/DictationButton'
import { Microphone } from '@/model/voice/microphone'
import { GatewayTranscriber } from '@/model/voice/transcription'
import { socketFactory } from './fakeSocket'

const gateway = {
  profile: 'first',
  contact: (id: string) => ({ id, kind: 'agent', details: { profile: gateway.profile } })
}
const sockets = socketFactory()
const transcriber = new GatewayTranscriber({ gatewayId: 'gw', http: () => null, makeSocket: sockets })
vi.mock('@/model/react', () => ({ useGateway: () => gateway }))
vi.mock('@/model/voice/services', () => ({ voiceServices: () => ({ transcriber }) }))

let root: Root
afterEach(() => {
  act(() => root.unmount())
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

it.each(['profile', 'contact'])('retires live dictation on a %s change with identical draft text', async (change) => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  const page = document.createElement('div')
  root = createRoot(page)
  gateway.profile = 'first'
  const close = vi.fn()
  vi.spyOn(Microphone, 'open').mockResolvedValue({ close } as unknown as Microphone)
  const draw = (contact: string, write: (value: string) => void) =>
    act(() => {
      root.render(
        <TooltipProvider>
          <DictationButton gatewayId="gw" size={28} contactId={contact} text="مرحبا" onText={write} onChange={write} />
        </TooltipProvider>
      )
    })
  const first = vi.fn()
  const second = vi.fn()
  draw('bot', first)
  const start = () => page.querySelector<HTMLButtonElement>('[aria-label="Dictate through your gateway"]')!.click()
  await act(async () => start())
  const old = sockets.last
  old.open()
  if (change === 'profile') gateway.profile = 'second'
  draw(change === 'contact' ? 'other' : 'bot', second)
  expect(close).toHaveBeenCalledOnce()
  expect(old.closedWith).toBe(1000)
  await act(async () => start())
  const active = sockets.last
  expect(active).not.toBe(old)
  active.open()
  act(() => {
    old.receive(JSON.stringify({ type: 'partial', text: 'late' }))
    active.receive(JSON.stringify({ type: 'partial', text: 'بك' }))
  })
  expect(first).not.toHaveBeenCalled()
  expect(second).toHaveBeenCalledExactlyOnceWith('مرحبا بك')
})
