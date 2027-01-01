// @vitest-environment jsdom
/** The tools behind a Bot's reply, beside it (src/features/thread/replyToolsModel.ts, ReplyTools.tsx). */
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { ReplyTools } from '@/features/thread/ReplyTools'
import { replyTools } from '@/features/thread/replyToolsModel'
import { transcriptRows } from '@/features/thread/transcriptRows'
import { finishedWork, type TurnWorkOptions } from '@/features/thread/turnWork'
import type { ToolStep, TranscriptItem } from '@/model/chat/transcriptItem'

// jsdom has neither, and the theme asks.
vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
  window.ResizeObserver = class { observe() {} unobserve() {} disconnect() {} } as never
})

const secret = { context: '/SECRET/notes.md', summary: 'SECRET', command: 'npm test --token SECRET', output: 'SECRET' }
let calls = 0
/** `!` after a name: that call failed. */
const used = (...names: string[]): TranscriptItem['content'] => ({ kind: 'activity', steps: names.map((call): ToolStep => ({ id: `call-${calls++}`, name: call.replace('!', ''), ...secret, state: call.endsWith('!') ? 'failed' : 'done' })) })
const says = (text: string) => ({ kind: 'assistant', text }) as const
const user = { kind: 'user', text: 'Go' } as const
const progress: TranscriptItem['content'] = { kind: 'progress', todos: [{ id: 'a', text: 'Check', status: 'done' }], helpers: [] }
const transcript = (...contents: TranscriptItem['content'][]): TranscriptItem[] => contents.map((content, id) => ({ id, content, rowId: null, reactions: [], date: null }))

const finished = (items: TranscriptItem[], more: Partial<TurnWorkOptions> = {}) => finishedWork(items, { running: false, turnStart: items.length, times: {}, showsTools: false, session: false, ...more })
const shown = (items: TranscriptItem[], showsTools = false) =>
  transcriptRows(items, items.length, 0, [], showsTools, finished(items, { showsTools })).flatMap<number | 'work'>((row) => (row.kind === 'item' ? [row.index] : row.kind === 'work' ? ['work'] : []))

describe('in a Bot’s chat', () => {
  it('every message stays, and the turn’s tools go with the last one', () => {
    const items = transcript(user, used('read_file'), says('Looking'), used('terminal'), says('Done'), progress, user, says('Hi'))
    expect(finished(items).map(({ at, folded, beside }) => ({ at, folded, beside }))).toEqual([{ at: 4, folded: [1, 3, 5], beside: true }])
    expect(shown(items)).toEqual([0, 2, 4, 6, 7])
    expect(shown(items, true)).toEqual([0, 2, 4, 6, 7])
  })

  it('a turn that ended without a reply keeps its tools in their place', () => {
    const items = transcript(user, used('terminal'), { kind: 'notice', text: 'Stopped' })
    expect(shown(items)).toEqual([0, 'work', 2])
  })

  it('never says how long a reply took', () => {
    const items = transcript(user, used('terminal'), says('Done'))
    const [work] = finished(items, { times: { 2: { seconds: 134, steps: [] } } })
    expect(replyTools(work, items, false).title).toBe('Ran npm test')
  })
})

describe('the mark', () => {
  const mark = (...calls: string[]) => {
    const items = transcript(user, used(...calls), says('Done'))
    return replyTools(finished(items)[0], items, false)
  }

  it('counts its steps and knows when one failed', () => {
    expect(mark('web_search', 'terminal')).toMatchObject({ failed: false, title: '2 steps' })
    expect(mark('web_search', 'terminal!')).toMatchObject({ failed: true, title: '2 steps' })
  })
})

describe('opened', () => {
  let root: Root | undefined
  afterEach(() => {
    act(() => root?.unmount())
    document.body.replaceChildren()
  })

  async function open(showsTools: boolean) {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    const items = transcript(user, used('read_file', 'terminal!'), says('Looking'), used('read_file'), says('Done'), progress)
    const page = document.body.appendChild(document.createElement('div'))
    const menu = vi.fn()
    root = createRoot(page)
    const tools = replyTools(finished(items, { showsTools })[0], items, showsTools)
    act(() => root!.render(<div onContextMenu={menu}><ReplyTools used={tools} /></div>))
    const button = page.querySelector('button')!
    expect(button.getAttribute('aria-expanded')).toBe('false')
    expect(button.getAttribute('aria-label')).toBe('3 steps, something didn’t work')
    await act(async () => button.click())
    expect(button.getAttribute('aria-expanded')).toBe('true')
    expect(document.querySelector('[role="dialog"]')).toBeNull()
    return { list: document.getElementById(button.getAttribute('aria-controls')!)!, menu }
  }

  it('tells every step in order in Simple, never a whole path or command, or what came back', async () => {
    const { list } = await open(false)
    expect([...list.querySelectorAll('li')].map((row) => row.textContent)).toEqual(['Read notes.md', 'Couldn’t run npm test', 'Read notes.md'])
    expect(document.body.innerHTML).not.toContain('SECRET')
  })

  it('has every step and the to-do list in Advanced', async () => {
    const { list } = await open(true)
    expect(list.querySelectorAll('.activity-step')).toHaveLength(3)
    expect(list.textContent).toContain('SECRET')
    expect(list.textContent).toMatch(/1 of 1|to-do|Check/)
  })

  it('doesn’t open the message’s own menu on a right-click inside', async () => {
    const { list, menu } = await open(false)
    act(() => void list.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true })))
    expect(menu).not.toHaveBeenCalled()
  })
})
