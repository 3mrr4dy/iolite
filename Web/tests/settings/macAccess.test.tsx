// @vitest-environment jsdom
/** Settings › Mac access: Computer Use shows the Mac app's mode and marks only what a real click may change. */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { MacAccessState } from '@/features/settings/macAccess'
import { MacAccessSettings } from '@/features/settings/MacAccessSettings'

const account: MacAccessState = {
  paired: true, connected: true, checking: false, enabled: true, account: true, accessibility: false, screenCapture: false,
  computerUse: 'foreground', folder: null, remembered: false, warning: null, decision: 'allow', reviewChanges: false,
  preview: false, overrides: {}, commandCount: 0, apps: [], busy: false, shortcut: null
}

let root: Root
let host: HTMLElement

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  host = document.body.appendChild(document.createElement('div'))
  root = createRoot(host)
  act(() => root.render(<MacAccessSettings />))
})

afterEach(() => {
  act(() => root.unmount())
  host.remove()
  vi.unstubAllGlobals()
})

/** The Mac app's answer, as its isolated script sends it. */
function show(change: Partial<MacAccessState> = {}) {
  act(() => void document.dispatchEvent(new CustomEvent('iolite:mac-state', { detail: JSON.stringify({ ...account, ...change }) })))
}

function group() {
  return [...host.querySelectorAll('[role=group]')].find((item) => document.getElementById(item.getAttribute('aria-labelledby')!)?.textContent === 'Computer Use')
}
const modes = () => [...group()!.querySelectorAll('button')]
const chosen = () => modes().filter((button) => button.getAttribute('aria-pressed') === 'true').map((button) => button.textContent)
const detail = () => document.getElementById(group()!.getAttribute('aria-describedby')!)!.textContent
const permissions = () => host.querySelector('[data-mac-access=accessibility]')

describe('Computer Use', () => {
  it('shows the three modes without opening Advanced, and lets only the others be chosen', () => {
    show()
    expect(modes().map((button) => button.textContent)).toEqual(['Off', 'Foreground', 'Background'])
    expect(chosen()).toEqual(['Foreground'])
    expect(modes().map((button) => [button.dataset.macAccess, button.dataset.macKey])).toEqual([
      ['computerUse', 'off'], [undefined, 'foreground'], ['computerUse', 'background']
    ])
  })

  it('waits for the Mac app before showing another mode', () => {
    show()
    act(() => modes()[2].click())
    expect(chosen()).toEqual(['Foreground'])
    show({ computerUse: 'background' })
    expect(chosen()).toEqual(['Background'])
  })

  it.each([
    ['off', 'can’t open apps', false],
    ['foreground', 'to the front', true],
    ['background', 'allow it once, for this task, or always for that app', true]
  ] as const)('describes %s, and that commands are separate', (computerUse, words, needsPermissions) => {
    show({ computerUse })
    expect(detail()).toContain(words)
    expect(detail()).toContain('Commands have their own rules')
    expect(permissions() !== null).toBe(needsPermissions)
  })

  it('says when another rule already blocks it', () => {
    show({ overrides: { window: 'deny' } })
    expect(detail()).toContain('Your rule for app windows')
    show({ decision: 'deny' })
    expect(detail()).toBe('Never allow blocks Computer Use.')
    expect(modes().every((button) => button.disabled)).toBe(true)
  })

  it.each([
    ['a project folder', { account: false, computerUse: null }],
    ['access turned off', { enabled: false }],
    ['a Mac app that doesn’t report it', { computerUse: undefined }]
  ])('isn’t shown for %s', (_, change) => {
    show(change)
    expect(group()).toBeUndefined()
  })
})
