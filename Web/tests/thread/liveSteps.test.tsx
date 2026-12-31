// @vitest-environment jsdom
/** A running Bot's waiting line, and the one list that opens under it and then under the reply (WorkingLine.tsx, WorkEntries.tsx, WorkFold.tsx, ReplyTools.tsx). */
import { act, type ReactNode, useState } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { BotGlyph } from '@/components/avatar/BotGlyph'
import { chatPreferences } from '@/features/settings/chatPreferences'
import { glideCapsule } from '@/features/thread/capsuleGlide'
import { nowDoing } from '@/features/thread/liveActivity'
import { ReplyTools } from '@/features/thread/ReplyTools'
import { replyTools } from '@/features/thread/replyToolsModel'
import { OpenedRunsContext } from '@/features/thread/StepLines'
import { StreamingReply } from '@/features/thread/StreamingReply'
import { finishedWork } from '@/features/thread/turnWork'
import { callsNote, usedTools } from '@/features/thread/usedTools'
import { WorkPanel } from '@/features/thread/WorkPanel'
import { WorkPanelContext } from '@/features/thread/workPanelModel'
import { ChatContactContext, WorkingLine } from '@/features/thread/WorkingLine'
import { StreamSignal } from '@/model/chat/threadContext'
import { macDetails } from '@/model/chat/macAct'
import { ThreadState } from '@/model/chat/threadState'
import type { Contact } from '@/model/contact'
import type { StepState, ToolStep, TranscriptItem } from '@/model/chat/transcriptItem'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})

vi.mock('@/model/react', () => ({ useApp: () => ({ active: null }), useActiveGateway: () => null }))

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

describe('usedTools while they run', () => {
  it('has one row for each kind of tool, with how its calls went so far', () => {
    const [files, commands] = usedTools([step('a', 'read_file', 'done', { duration: 1 }), step('b', 'terminal'), step('c', 'read_file', 'failed', { duration: 2 }), step('d', 'think'), step('e', 'read_file', 'running', { progress: '40%' })])
    expect(files).toMatchObject({ id: 'a', count: 3, failed: 1, active: 1, seconds: 3, running: 'read_file', progress: '40%' })
    expect(callsNote(files)).toBe('1 of 2 before didn’t work')
    expect(commands).toMatchObject({ label: 'Ran commands', count: 1, active: 0, running: null })
  })

  it('takes a percentage from a running tool, never its words', () => {
    expect(usedTools([step('a', 'terminal', 'running', { progress: 'Reading /PRIVATE/path' })])[0].progress).toBeNull()
  })

  it('says what the browser was asked to do, and not where', () => {
    const [tool] = usedTools([step('a', 'browser_navigate'), step('b', 'browser_click'), step('c', 'browser_click')])
    expect([tool.label, tool.actions.map(({ label, count }) => [label, count])]).toEqual(['Used the browser', [['Open a page', 1], ['Click', 2]]])
  })
})

describe('on the page', () => {
  let root: Root
  let page: HTMLElement
  let opened: Set<string>
  beforeEach(() => {
    vi.useFakeTimers()
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    opened = new Set()
    page = document.body.appendChild(document.createElement('div'))
    root = createRoot(page)
  })
  afterEach(() => {
    act(() => root.unmount())
    page.remove()
    vi.useRealTimers()
    vi.unstubAllGlobals()
  })
  const show = (what: ReactNode) => act(() => root.render(<OpenedRunsContext value={opened}>{what}</OpenedRunsContext>))
  const draw = (steps: ToolStep[]) => show(<WorkingLine words={{ text: 'Looking at an image…' }} steps={steps} simple agentName="Scout" still={false} />)
  const toggle = () => page.querySelector<HTMLButtonElement>('button[aria-expanded]')!
  const press = () => act(() => toggle().click())
  const settle = () => act(() => void vi.advanceTimersByTime(1000))
  const rows = () => [...page.querySelectorAll('ol[aria-label="What it did"] > li')].map((row) => row.textContent)

  it('opens only when pressed, follows the steps, and shows no whole path or result', () => {
    draw([step('a', 'terminal')])
    draw([step('a', 'terminal'), step('b', 'vision_analyze', 'running')])
    settle()
    expect(rows()).toEqual([])
    press()
    expect(document.getElementById(toggle().getAttribute('aria-controls')!)?.querySelector('ol')).not.toBeNull()
    expect(rows()).toEqual(['Ran path', 'Looking at an image'])
    const kept = page.querySelectorAll('li')[1]
    draw([step('a', 'terminal'), step('b', 'vision_analyze', 'failed'), step('c', 'patch', 'running')])
    expect(rows()).toEqual(['Ran path', 'Couldn’t look at an image', 'Editing path'])
    expect(page.querySelectorAll('li')[1]).toBe(kept)
    expect(kept.querySelector('[aria-label="Didn’t work"]')).not.toBeNull()
    // Only what came in while it was open makes its own room.
    expect([...page.querySelectorAll('li')].map((row) => row.hasAttribute('data-fresh'))).toEqual([false, false, true])
    expect(page.innerHTML).not.toContain('PRIVATE')
  })

  it('stays on the page while it closes, out of reach, and turns back when pressed on its way', () => {
    draw([step('a', 'terminal')])
    press()
    press()
    expect(toggle().getAttribute('aria-expanded')).toBe('false')
    expect(page.querySelector('.work-fold')?.hasAttribute('inert')).toBe(true)
    press()
    settle()
    expect(page.querySelector('.work-fold')?.hasAttribute('inert')).toBe(false)
    press()
    settle()
    expect(page.querySelector('.work-fold')).toBeNull()
  })

  const finished = (names: string[]) => {
    const steps = names.map((name, at) => step(String(at), name))
    const items: TranscriptItem[] = [{ kind: 'user', text: 'Go' } as const, { kind: 'activity', steps } as const, { kind: 'assistant', text: 'Done' } as const].map((content, id) => ({ id, content, rowId: null, reactions: [], date: null }))
    const [work] = finishedWork(items, { running: false, turnStart: 3, times: {}, showsTools: false, session: false })
    return { steps, used: replyTools(work, items, false) }
  }

  it('is the same list under the finished reply, as you left it', () => {
    const { steps, used } = finished(['terminal', 'vision_analyze'])
    draw(steps)
    press()
    const before = rows()
    show(<ReplyTools used={used} />)
    expect(toggle().getAttribute('aria-expanded')).toBe('true')
    expect(rows()).toEqual(before)
    press()
    settle()
    expect(rows()).toEqual([])
    show(null)
    show(<ReplyTools used={used} />)
    expect(toggle().getAttribute('aria-expanded')).toBe('false')
  })

  it('stays closed under the finished reply when you never opened it', () => {
    const { steps, used } = finished(['terminal'])
    draw(steps)
    show(<ReplyTools used={used} />)
    settle()
    expect(rows()).toEqual([])
  })

  it.each([
    ['a session, above the words it was open before', true, true],
    ['a Bot, under them', false, false]
  ])('stays open while the words come, and goes once you close it: %s', (_, session, above) => {
    const thread = { state: new ThreadState(), streaming: new StreamSignal() }
    const steps = [step('a', 'terminal')]
    const reply = (streams: boolean) => show(<StreamingReply thread={thread} agentName="Scout" joinsAbove={false} streams={streams} working={{ text: 'Reviewing results…' }} steps={steps} simple still={false} session={session} onDrawn={() => undefined} />)
    reply(false)
    press()
    const list = page.querySelector('.work-fold')!
    thread.state.beginTurn()
    thread.state.apply({ type: 'message.delta', session_id: 's', payload: { text: 'All good, everything passed. ' } } as never)
    reply(true)
    act(() => void vi.advanceTimersByTime(500))
    const words = page.querySelector('article')!
    expect(page.querySelector('.work-fold')).toBe(list)
    expect(Boolean(list.compareDocumentPosition(words) & Node.DOCUMENT_POSITION_FOLLOWING)).toBe(above)
    press()
    expect(page.querySelector('.work-fold')).toBe(list)
    act(() => void vi.advanceTimersByTime(400))
    expect(page.querySelector('.activity-line')).toBeNull()
  })

  describe('a Bot’s bubble', () => {
    const bot = { id: 'scout', name: 'Scout', kind: 'agent', activity: 'working', memberIds: [] } as unknown as Contact
    const wrapped = { operation: 'press', [macDetails]: { app: 'SecretApp', reason: 'SecretReason' } } as Partial<ToolStep>
    const phases: [string, { text: string; target?: string; progress?: string }, ToolStep[] | null][] = [
      ['thinking', { text: 'Thinking…' }, null],
      ['a tool with a target', { text: 'Reading', target: 'SecretFile', progress: '40%' }, [step('a', 'read_file', 'running', { progress: '40%' })]],
      ['a press on the Mac', { text: 'Pressing SecretButton…' }, [step('a', 'read_file'), step('b', 'mac_window', 'running', wrapped)]],
      ['a step that failed', { text: 'Reviewing Mac results…' }, [step('a', 'read_file'), step('b', 'mac_window', 'failed', wrapped)]],
      ['several at once', { text: 'Running 3 tools…' }, [step('a', 'read_file'), step('c', 'terminal', 'running'), step('d', 'web_search', 'running')]],
      ['to-dos', { text: 'Working…', progress: '2 of 5 done' }, [step('a', 'read_file')]],
      ['typing', { text: 'Typing…' }, [step('a', 'read_file')]]
    ]
    const line = (words: { text: string; since?: number }, steps: ToolStep[] | null, still = false) =>
      show(<ChatContactContext value={bot}><WorkingLine words={words} steps={steps} simple agentName="Scout" still={still} /></ChatContactContext>)
    const bubble = () => page.querySelector<HTMLElement>('.reply-capsule')!
    const row = () => bubble().querySelector('.working-row')!
    /** Everything it says, seen or spoken. */
    const says = () => [bubble().textContent, ...[bubble(), ...bubble().querySelectorAll('*')].flatMap((node) => ['title', 'aria-label', 'aria-description', 'aria-valuetext'].map((name) => node.getAttribute(name)))].filter(Boolean)

    it('says only that it works, in the same drawing, whatever the tools do', () => {
      line(phases[0][1], null)
      const [first, look] = [row(), row().outerHTML]
      for (const [name, words, steps] of phases) {
        line(words, steps)
        settle()
        expect(row(), name).toBe(first)
        expect(row().outerHTML, name).toBe(look)
        expect(says(), name).toEqual(['Scout is working', ...(steps ? ['Scout’s steps'] : [])])
      }
    })

    it('leaves its face to the bubble: nothing else has it blink or look aside', () => {
      vi.spyOn(Element.prototype, 'getBoundingClientRect').mockReturnValue({ top: 10, bottom: 36, width: 26 } as DOMRect)
      const animate = vi.fn()
      Element.prototype.animate = animate as never
      show(<BotGlyph id="scout" main={false} working={false} cutOut={false} size={26} />)
      act(() => void vi.advanceTimersByTime(12_000))
      expect(animate).toHaveBeenCalled()
      line(phases[0][1], null)
      expect(row().querySelector('.reply-face .bot-glyph')).not.toBeNull()
      animate.mockClear()
      act(() => void vi.advanceTimersByTime(60_000))
      expect(animate).not.toHaveBeenCalled()
      delete (Element.prototype as { animate?: unknown }).animate
      vi.restoreAllMocks()
    })

    it('waits while it’s scrolled out of sight', () => {
      let sees: (entries: { isIntersecting: boolean }[]) => void = () => undefined
      vi.stubGlobal('IntersectionObserver', class { constructor(told: typeof sees) { sees = told } observe() {} disconnect() {} })
      line(phases[0][1], null)
      act(() => sees([{ isIntersecting: true }]))
      expect(row().hasAttribute('data-away')).toBe(false)
      act(() => sees([{ isIntersecting: false }]))
      expect(row().hasAttribute('data-away')).toBe(true)
    })

    it('stays still with less motion asked for in the app', () => {
      chatPreferences.set('reducedMotion', true)
      line(phases[0][1], null)
      expect(row().hasAttribute('data-moving')).toBe(false)
      act(() => chatPreferences.set('reducedMotion', false))
      expect(row().hasAttribute('data-moving')).toBe(true)
    })

    it('adds only the time once it has gone on a while', () => {
      line({ text: 'Thinking…', since: Date.now() - 158_000 }, null)
      expect(says()).toEqual(['Scout is working2m 38s', 'Total reply time', expect.stringMatching(/^Total reply time, 2 min/)])
    })

    it.each([
      ['Stopping…', false, 'Stopping…', 'stopping'],
      ['Reconnecting…', true, 'Reconnecting…', 'disconnected'],
      ['Reading SecretFile…', true, 'Reconnecting…', 'disconnected']
    ])('says what holds the reply up, and nothing moves: %s', (text, still, shown, tone) => {
      line({ text }, [step('a', 'read_file', 'running')], still)
      expect(bubble().querySelector('[role="status"]')?.textContent).toBe(shown)
      expect([row().getAttribute('data-tone'), row().hasAttribute('data-moving'), bubble().querySelector('.thinking-dots')]).toEqual([tone, false, null])
    })

    it('opens and closes the panel that has the details, and only when pressed', () => {
      const steps = [step('a', 'read_file', 'done', { context: 'notes.md' }), step('b', 'terminal', 'failed', { exitCode: 1 })]
      function Chat({ running }: { running: boolean }) {
        const [shown, setShown] = useState<number | null>(null)
        return (
          <WorkPanelContext value={{ shown, live: running ? 1 : null, show: setShown }}>
            <ChatContactContext value={bot}>{running ? <WorkingLine words={{ text: 'Running a command…' }} steps={steps} simple agentName="Scout" still={false} /> : <ReplyTools used={finishedUse} />}</ChatContactContext>
            <WorkPanel turn={shown !== null ? { key: String(shown), asked: 'Go', steps, running, seconds: null } : null} onClose={() => setShown(null)} />
          </WorkPanelContext>
        )
      }
      const { used: finishedUse } = finished(['read_file', 'terminal'])
      const panel = () => page.querySelector('#work-panel:not([data-leaving])')
      show(<Chat running />)
      settle()
      expect(panel()).toBeNull()
      press()
      expect(panel()?.textContent).toContain('Read notes.md')
      expect(panel()?.textContent).toContain('It ended with an error (1)')
      expect(says()).toEqual(['Scout is working', 'Scout’s steps'])
      press()
      expect(panel()).toBeNull()
      press()
      show(<Chat running={false} />)
      expect(panel()?.textContent).toContain('Read notes.md')
      press()
      expect(panel()).toBeNull()
      press()
      expect(panel()).not.toBeNull()
    })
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

  it('fits the timer while hidden and resumes gliding from that width', () => {
    const { animate, change } = capsule()
    change(74)
    const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)
    try {
      change(98)
      expect(animate).not.toHaveBeenCalled()
      hidden.mockReturnValue(false)
      change(105)
      expect(animate).toHaveBeenCalledWith([{ width: '98px' }, { width: '105px' }], expect.anything())
    } finally {
      hidden.mockRestore()
    }
  })

  it('jumps with a resized window or reduced motion', () => {
    const { animate, change } = capsule()
    change(100)
    change(180, 300)
    change(120, 300, true)
    expect(animate).not.toHaveBeenCalled()
  })
})
