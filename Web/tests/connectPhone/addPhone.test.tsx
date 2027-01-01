// @vitest-environment jsdom
/** Add iPhone: the iPhone uses the web origin (src/features/settings/gateway/AddPhoneDialog.tsx). */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { AddPhoneDialog } from '@/features/settings/gateway/AddPhoneDialog'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})

const phoneAddress = 'https://bot.example.ts.net'
let root: Root

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', phoneAddress)
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(async () => {
  await act(async () => root.unmount())
  document.body.replaceChildren()
  vi.unstubAllGlobals()
  vi.unstubAllEnvs()
})

const show = () => act(async () => root.render(<AddPhoneDialog open onOpenChange={() => {}} />))

it('points the iPhone at the same relay as the phone browser', async () => {
  await show()
  await vi.waitFor(() => expect(document.querySelector('img')?.alt).toBe(`QR code that opens ${phoneAddress}`))
  expect(document.body.textContent).toContain('Scan Code')
  expect(document.querySelectorAll('[role=dialog]')).toHaveLength(1)
})

it('offers manual setup without inventing a relay on localhost', async () => {
  vi.stubEnv('VITE_USUALBOT_PHONE_ORIGIN', '')
  await show()
  expect(document.querySelector('img')).toBeNull()
  expect(document.body.textContent).toContain('Tailscale')
})
