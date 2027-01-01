// @vitest-environment jsdom
/** At the public address the server's gateways are used, not changed: no view offers adding, renaming or signing in to one. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { MemoryRouter } from 'react-router'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { AppInfo, GatewaySummary } from '@shared/api'
import { TooltipProvider } from '@/components/ui/tooltip'
import { makeDemoGateway } from '@/demo'
import { CloudMachinesSection } from '@/features/settings/gateway/CloudMachinesSection'
import { SettingsView } from '@/features/settings/SettingsView'
import { GatewayStatusButton } from '@/features/sidebar/GatewayStatusButton'
import { AppModel } from '@/model/AppModel'
import { cloudMachines } from '@/model/cloud/CloudMachines'
import { AppProvider } from '@/model/react'

const screen = vi.hoisted(() => {
  const size = { phone: false }
  window.matchMedia = (() => ({ get matches() { return size.phone }, addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
  window.scrollTo = () => undefined
  return size
})

const work: GatewaySummary = { id: 'demo-work', name: 'Work', address: 'https://hermes.example.com', signedIn: true }
const old: GatewaySummary = { id: 'old', name: 'Old', address: 'https://old.example.com', signedIn: false }
const info = (gateways: GatewaySummary[]): AppInfo => ({ build: { version: '1.0', build: 0, commit: 'test' }, demo: false, gateways, allowedGateways: [] })

const undo: Array<() => void> = []
afterEach(() => {
  for (const step of undo.splice(0).reverse()) step()
  screen.phone = false
  window.localStorage.clear()
  vi.unstubAllGlobals()
})

function appWith(gatewaysFixed: boolean, gateways = [work, old]) {
  const renameGateway = vi.fn(async () => work)
  const api = { app: async () => info(gateways), renameGateway, signOut: async () => undefined, removeGateway: async () => undefined }
  const app = new AppModel(info(gateways), { api, session: null, gatewaysFixed, makeGateway: (summary) => makeDemoGateway(summary, Date.now(), new URLSearchParams()) })
  undo.push(() => app.stop())
  app.start()
  return { app, renameGateway }
}

async function show(app: AppModel, view: 'menu' | 'settings' | 'cloud') {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  const place = document.body.appendChild(document.createElement('div'))
  const root = createRoot(place)
  undo.push(() => {
    act(() => root.unmount())
    place.remove()
  })
  await act(async () =>
    root.render(
      <MemoryRouter initialEntries={[screen.phone ? '/settings' : '/settings/gateway']}>
        <AppProvider app={app}>
          <TooltipProvider>{view === 'menu' ? <GatewayStatusButton app={app} gateway={app.active!} /> : view === 'cloud' ? <CloudMachinesSection app={app} /> : <SettingsView />}</TooltipProvider>
        </AppProvider>
      </MemoryRouter>
    )
  )
  if (view === 'menu') await act(async () => void place.querySelector('button')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })))
  return document.body.textContent
}

describe.each([
  ['the sidebar’s menu', 'menu', false, ['Add Gateway…', 'Rename Gateway…', 'Choose it to sign in again']],
  ['Settings', 'settings', false, ['Add Gateway…', 'Sign In…']],
  ['Settings on a phone', 'settings', true, ['Add Gateway', 'Tap to sign in again']]
] as const)('%s', (_name, view, phone, controls) => {
  it('offers them where iolite runs, and not at the public address', async () => {
    screen.phone = phone
    const text = await show(appWith(false).app, view)
    for (const control of controls) expect(text).toContain(control)
    for (const step of undo.splice(0).reverse()) step()

    const fixed = await show(appWith(true).app, view)
    for (const control of controls) expect(fixed).not.toContain(control)
    // The gateways still show, and so does leaving.
    for (const kept of ['Work', 'Old', 'Signed out']) expect(fixed).toContain(kept)
    if (!phone) expect(fixed).toContain('Sign Out…')
  })
})

it('shows the name in Settings without a field for it', async () => {
  await show(appWith(false).app, 'settings')
  expect(document.querySelector('#gateway-name')).not.toBeNull()
  for (const step of undo.splice(0).reverse()) step()
  await show(appWith(true).app, 'settings')
  expect(document.querySelector('#gateway-name')).toBeNull()
})

it('doesn’t talk about the limit where nothing can be added', async () => {
  const both = [work, { ...old, signedIn: true }]
  expect(await show(appWith(false, both).app, 'settings')).toContain('two gateways at most')
  for (const step of undo.splice(0).reverse()) step()
  expect(await show(appWith(true, both).app, 'settings')).not.toContain('two gateways at most')
})

it('lists Hermes Cloud machines without adding them', async () => {
  for (const fixed of [false, true]) {
    const { app } = appWith(fixed, [work])
    const cloud = cloudMachines(app)
    cloud.load = async () => undefined
    cloud.machines = [{ id: 'studio', name: 'Studio', account: 'a', address: 'https://studio.example.com', state: 'running' }]
    cloud.phase = { kind: 'ready' }
    expect(await show(app, 'cloud')).toContain('Studio')
    expect([...document.querySelectorAll('button')].map((button) => button.textContent)).toEqual(fixed ? [] : ['Add'])
    for (const step of undo.splice(0).reverse()) step()
  }
})

it('does nothing when asked anyway, from a shortcut or a link', async () => {
  const { app, renameGateway } = appWith(true, [work])
  expect(app.canAddGateway).toBe(false)
  app.addGateway()
  await app.rename(work.id, 'Mine')
  expect([app.active?.id, app.showsConnect, renameGateway.mock.calls]).toEqual([work.id, false, []])
})
