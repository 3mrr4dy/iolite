// @vitest-environment jsdom
// @vitest-environment-options {"url":"http://localhost:9186/g/work/c/forge"}
/** Sign Out in the Mac app, at the private local address: how the page gets to the sign-in sheet (Desktop/Navigation.swift, Application.swift). */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { afterEach, expect, it, vi } from 'vitest'
import { App } from '@/App'
import { desktop } from '@/desktop'
import { AppModel } from '@/model/AppModel'
import { browserSession, signingOutKey } from '@/model/browserSession'

const posted = vi.hoisted(() => {
  const actions: string[] = []
  Object.assign(window, {
    matchMedia: () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }),
    webkit: { messageHandlers: { usualDesktop: { postMessage: (action: string) => void actions.push(action) } } }
  })
  return actions
})

const info = { build: { version: '1.0', build: 0, commit: 'test' }, demo: false, gateways: [], allowedGateways: [] }
afterEach(() => {
  vi.unstubAllEnvs()
  vi.unstubAllGlobals()
  window.localStorage.clear()
  posted.length = 0
})

it('is this app’s own session only in a build with a public address', () => {
  expect(desktop).toBe(true)
  for (const [pin, own] of [['https://iolite.example.org', true], ['https://host.example.ts.net', false], ['', false]] as const) {
    vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', pin)
    const app = new AppModel(info)
    expect([app.signsOutBrowser, app.gatewaysFixed], pin).toEqual([own, own])
    expect(new AppModel({ ...info, demo: true }).signsOutBrowser).toBe(false)
  }
})

it('leaves for its first page, as the app’s window would refuse /login', () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
  const replace = vi.fn()
  vi.stubGlobal('window', Object.create(window, { location: { value: { origin: 'http://localhost:9186', replace } } }))
  browserSession()!.leave()
  expect(replace).toHaveBeenCalledExactlyOnceWith('/')
})

it('there asks the app for its sign-in sheet, with what was kept gone and no chats', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', 'https://iolite.example.org')
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('fetch', async () => Response.json({ error: 'sign_in', message: 'Sign in to iolite to continue.' }, { status: 401, headers: { 'x-iolite-session': 'required' } }))
  window.localStorage.setItem('usualbot.drafts.work', 'typed')
  window.localStorage.setItem('usualbot.' + signingOutKey, JSON.stringify({ who: null, ended: true }))
  const place = document.body.appendChild(document.createElement('div'))
  const root = createRoot(place)
  await act(async () => root.render(<App />))
  await act(() => vi.waitFor(() => expect(posted).toContain('expired')))
  expect(place.querySelector('[data-mac-sign-in]')?.textContent).toBe('Sign In')
  expect(window.localStorage.getItem('usualbot.drafts.work')).toBeNull()
  act(() => root.unmount())
  place.remove()
})
