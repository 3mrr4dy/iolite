// @vitest-environment jsdom
/** A running Bot's waiting line and what opens under it in the Simple view (WorkingLine.tsx, LiveSteps.tsx, liveActivity.ts). */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { glideCapsule } from '@/features/thread/capsuleGlide'
import { liveSteps, nowDoing } from '@/features/thread/liveActivity'
import { OpenedRunsContext } from '@/features/thread/StepLines'
import { WorkingLine } from '@/features/thread/WorkingLine'
import type { StepState, ToolStep } from '@/model/chat/transcriptItem'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})

const step = (id: string, name: string, state: StepState = 'done', more: Partial<ToolStep> = {}): ToolStep => ({ id, name, context: '/PRIVATE/path', summary: 'PRIVATE result', state, ...more })

describe('nowDoing', () => {
  it.each([
    ['vision_analyze', 'Looking at an image'],
    ['mac_window', 'Working in a Mac window'],
    ['request_mac_action', 'Working with your Mac'],
    ['browser_click', 'Using the browser'],
    ['mcp__harbor__search_catalog', 'Using Harbor'],
    ['sequential_thinking', 'Thinking'],
    ['not/a plain name', 'Using another tool']
  ])('%s', (tool, words) => {
    expect(nowDoing(tool)).toBe(words)
  })
})

describe('liveSteps', () => {
  it('counts the same thing done in a row once, and keeps what runs or failed apart', () => {
    const lines = liveSteps([step('a', 'read_file', 'done', { duration: 1 }), step('b', 'read_file', 'done', { duration: 2 }), step('c', 'read_file', 'failed'), step('d', 'think'), step('e', 'read_file', 'running')])
    expect(lines.map(({ id, label, count, seconds }) => [id, label, count, seconds])).toEqual([
      ['a', 'Looked at files', 2, 3],
      ['c', 'Couldn’t read files', 1, null],
      ['e', 'Reading a file', 1, null]
    ])
  })
})

describe('on the page', () => {
  let root: Root
  let page: HTMLElement
  beforeEach(() => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    page = document.body.appendChild(document.createElement('div'))
    root = createRoot(page)
  })
  afterEach(() => {
    act(() => root.unmount())
    page.remove()
    vi.unstubAllGlobals()
  })
  const opened = new Set<string>()
  const draw = (steps: ToolStep[]) =>
    act(() => root.render(<OpenedRunsContext value={opened}><WorkingLine words={{ text: 'Looking at an image…' }} steps={steps} simple agentName="Scout" still={false} /></OpenedRunsContext>))
  const toggle = () => page.querySelector<HTMLButtonElement>('button[aria-expanded]')!

  it('opens onto the steps by name, follows them as they finish, and shows nothing they were given', () => {
    draw([step('a', 'terminal'), step('b', 'vision_analyze', 'running')])
    expect(toggle().getAttribute('aria-label')).toBe('Scout’s steps so far, 2')
    expect(page.querySelector('ul')).toBeNull()
    act(() => toggle().click())
    const rows = () => [...page.querySelectorAll('li')].map((row) => [row.dataset.state, row.textContent])
    expect(document.getElementById(toggle().getAttribute('aria-controls')!)?.contains(page.querySelector('ul'))).toBe(true)
    expect(rows()).toEqual([['done', 'Ran commands'], ['running', 'Looking at an image']])
    draw([step('a', 'terminal'), step('b', 'vision_analyze', 'failed')])
    expect(rows()).toEqual([['done', 'Ran commands'], ['failed', 'Couldn’t look at an image']])
    expect(page.innerHTML).not.toContain('PRIVATE')
    act(() => toggle().click())
    expect(page.querySelector('ul')).toBeNull()
  })
})

describe('glideCapsule', () => {
  const capsule = () => {
    const room = document.createElement('div')
    room.innerHTML = '<div class="reply-capsule"><span></span></div>'
    const element = room.firstElementChild as HTMLElement
    let width = 100
    let roomWidth = 600
    Object.defineProperty(element, 'offsetWidth', { get: () => width })
    Object.defineProperty(room, 'clientWidth', { get: () => roomWidth })
    const animate = vi.fn(() => ({ cancel: vi.fn(), onfinish: null }))
    element.animate = animate as never
    const change = (next: number, inRoom = roomWidth, reduced = false) => {
      width = next
      roomWidth = inRoom
      glideCapsule(element.querySelector('span'), reduced)
    }
    return { animate, change }
  }

  it('moves from the old width to the new one, and not when nothing changed', () => {
    const { animate, change } = capsule()
    change(100)
    change(100)
    expect(animate).not.toHaveBeenCalled()
    change(180)
    expect(animate).toHaveBeenCalledWith([{ width: '100px' }, { width: '180px' }], expect.anything())
  })

  it('jumps with a resized window or reduced motion', () => {
    const { animate, change } = capsule()
    change(100)
    change(180, 300)
    change(120, 300, true)
    expect(animate).not.toHaveBeenCalled()
  })
})
