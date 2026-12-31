// @vitest-environment jsdom
/** Io on a page: how it moves between expressions, and how long a lost link waits before it shows. */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { IoStone, type IoState } from '@/components/avatar/IoStone'
import { useIoPresence } from '@/components/avatar/ioPresence'
import { type LinkState, linkNoteDelayMs, quietLink } from '@/gateway/linkStatus'
import { ChatContactContext, WorkingLine } from '@/features/thread/WorkingLine'
import { stoppingWords, thinkingWords } from '@/features/thread/transcriptRows'
import type { ChatThread } from '@/model/chat/ChatThread'
import { ThreadState } from '@/model/chat/threadState'
import type { ToolStep } from '@/model/chat/transcriptItem'
import { contactFromProfile, parseProfileRow } from '@/model/roster/profileRow'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})
vi.mock('@/model/react', () => ({ useApp: () => ({ active: null }), useActiveGateway: () => null }))

let root: Root
let host: HTMLElement
const animate = vi.fn((_frames: Keyframe[], _options?: KeyframeAnimationOptions) => ({ cancel: vi.fn() }))
let box: Partial<DOMRect>

beforeEach(() => {
  ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true
  vi.useFakeTimers()
  animate.mockClear()
  box = { width: 26, top: 10, bottom: 36, left: 10, right: 36 }
  Element.prototype.animate = animate as never
  vi.spyOn(Element.prototype, 'getBoundingClientRect').mockImplementation(() => box as DOMRect)
  host = document.body.appendChild(document.createElement('div'))
  root = createRoot(host)
})
afterEach(() => {
  act(() => root.unmount())
  host.remove()
  delete document.documentElement.dataset.reducedMotion
  delete document.documentElement.dataset.macOccluded
  vi.restoreAllMocks()
  vi.useRealTimers()
})

const show = (state: IoState) => act(() => root.render(<IoStone state={state} />))

describe('moving between expressions', () => {
  it('moves once for a change, from the tilt it had, and never for the same state again', () => {
    show('ready')
    expect(animate).not.toHaveBeenCalled()
    show('working')
    expect(animate).toHaveBeenCalledTimes(1)
    expect(animate.mock.calls[0][0][0].transform).toContain('rotate(-5deg)')
    expect(animate.mock.calls[0][1]?.iterations).toBeUndefined()
    show('working')
    expect(animate).toHaveBeenCalledTimes(1)
  })

  it('draws the check only for a confirmed reply', () => {
    show('working')
    show('failed')
    expect(animate).toHaveBeenCalledTimes(1)
    show('done')
    expect(animate).toHaveBeenCalledTimes(3)
    expect(animate.mock.contexts[2]).toBe(host.querySelector('.io-check'))
  })

  it.each([
    ['less motion is asked for', () => (document.documentElement.dataset.reducedMotion = '')],
    ['the Mac window is covered', () => (document.documentElement.dataset.macOccluded = '')],
    ['the tab is hidden', () => vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)],
    ['it is scrolled out of sight', () => (box = { ...box, top: -80, bottom: -54 })]
  ])('stays still while %s', (_, arrange) => {
    show('ready')
    arrange()
    show('needs-approval')
    expect(animate).not.toHaveBeenCalled()
    expect(host.querySelector('svg')?.dataset.ioState).toBe('needs-approval')
  })
})

function Presence({ link, thread = null }: { link: LinkState; thread?: ChatThread | null }) {
  return <output>{useIoPresence(thread, 'idle', link)}</output>
}
const presence = (link: LinkState, thread?: ChatThread) => {
  act(() => root.render(<Presence link={link} thread={thread} />))
  return host.textContent
}
const pass = (ms: number) => act(() => vi.advanceTimersByTime(ms))
const lost = (offlineSince: number | null = Date.now()): LinkState => ({ ...quietLink, applies: true, isOnline: false, offlineSince, kind: 'connecting' })

describe('a lost link', () => {
  it('greys the face only once it has lasted as long as the line under the name waits', () => {
    expect(presence(lost())).toBe('ready')
    pass(linkNoteDelayMs - 1)
    expect(host.textContent).toBe('ready')
    pass(1)
    expect(host.textContent).toBe('disconnected')
    expect(presence({ ...quietLink, applies: true })).toBe('ready')
  })

  it('says nothing about a quick reconnect', () => {
    presence(lost())
    pass(linkNoteDelayMs / 2)
    presence({ ...quietLink, applies: true })
    pass(linkNoteDelayMs * 2)
    expect(host.textContent).toBe('ready')
  })

  it('shows at once in a chat opened while the link is long gone', () => {
    expect(presence(lost(Date.now() - linkNoteDelayMs * 4))).toBe('disconnected')
  })
})

it('lets the check go by itself', () => {
  const state = new ThreadState()
  state.confirmedReplyAt = Date.now()
  const thread = { state, needsYou: false, isBusy: false } as ChatThread
  expect(presence(quietLink, thread)).toBe('done')
  pass(1500)
  expect(host.textContent).toBe('ready')
})

describe('the waiting line', () => {
  const main = contactFromProfile(parseProfileRow({ name: 'default', display_name: 'المساعد' })!)
  const face = (words: string, steps: ToolStep[] | null = null) => {
    act(() => root.render(<ChatContactContext value={main}><WorkingLine words={{ text: words }} steps={steps} agentName="iolite" still={false} /></ChatContactContext>))
    pass(1000)
    return host.querySelector<SVGElement>('.reply-face .io-stone')!
  }

  it('offers a separate stop button only while a Mac command is actually running', () => {
    const steps = [{ id: 'tool', name: 'mac_run', context: '', state: 'running' as const }]
    act(() => root.render(<ChatContactContext value={main}>
      <WorkingLine words={{ text: 'Running a command on Mac' }} steps={steps} agentName="iolite" still />
    </ChatContactContext>))
    const button = () => host.querySelector('button[data-stop-command]')
    expect(button()).toBeNull()
    document.documentElement.dataset.macCommand = 'first'
    act(() => { document.dispatchEvent(new Event('iolite:command')) })
    expect(button()?.getAttribute('data-stop-command')).toBe('first')
    // Beside the bubble, which stays as it was.
    expect(host.querySelector('.reply-capsule [data-stop-command]')).toBeNull()
    expect(host.querySelector('button[aria-expanded]')).not.toBeNull()
    delete document.documentElement.dataset.macCommand
    act(() => { document.dispatchEvent(new Event('iolite:command')) })
    expect(button()).toBeNull()
  })

  it('keeps one resting face whatever runs, and stays left to right beside an Arabic name', () => {
    const waiting = face(thinkingWords)
    expect(waiting.dataset.ioState).toBe('ready')
    expect(host.querySelectorAll('.io-eye')).toHaveLength(2)
    animate.mockClear()
    expect(face('Reading a file…', [{ id: 'a', name: 'read_file', context: '', state: 'running' }])).toBe(waiting)
    expect(waiting.dataset.ioState).toBe('ready')
    expect(animate).not.toHaveBeenCalled()
    expect(host.querySelector('.working-row')?.getAttribute('dir')).toBe('ltr')
  })

  it('is stopping, not stopped, until Hermes says so', () => {
    expect(face(stoppingWords).dataset.ioState).toBe('stopping')
  })
})
