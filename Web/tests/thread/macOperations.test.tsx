// @vitest-environment jsdom
/** What a Mac app or window call did, in the list of a turn's tools (macOperation.ts, usedTools.ts, StoryList.tsx). */
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { StepList } from '@/features/thread/StepLines'
import { actionNote, usedTools } from '@/features/thread/usedTools'
import { StoryList } from '@/features/thread/StoryList'
import { readMacOperation } from '@/model/chat/macOperation'
import { startedStep } from '@/model/chat/toolSteps'
import { keepLiveDetails } from '@/model/chat/threadKept'
import { ThreadState } from '@/model/chat/threadState'
import { parseHistory, type ToolStep } from '@/model/chat/transcriptItem'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})

const wrapped = (name: string, operation: string, id: string) => ({
  role: 'tool', name: 'tool_call', tool_call_id: id, args: { calls: [{ name, arguments: { operation, app_name: 'Helium', value: 'PRIVATE' } }] }
})
const stepsOf = (state: ThreadState) => state.items.flatMap(({ content }) => (content.kind === 'activity' ? content.steps : []))
const history = (...calls: object[]) => ThreadState.fromHistory(parseHistory([{ role: 'user', text: 'Go' }, ...calls, { role: 'assistant', text: 'Done' }]), false)
const sixCalls = () => history(
  wrapped('mac_app', 'open', 'a'), wrapped('mac_window', 'inspect', 'b'), wrapped('mac_app', 'activate', 'c'),
  wrapped('mac_window', 'key', 'd'), wrapped('mac_window', 'key', 'e'), wrapped('mac_window', 'inspect', 'f')
)
const read = (name: string, args: unknown): string | undefined => {
  const step: ToolStep = { id: 'a', name, context: '', state: 'done' }
  readMacOperation(step, args)
  return step.operation
}

describe('reading the operation', () => {
  it('takes it from a live call and from the one Hermes wrapped', () => {
    expect(startedStep({ tool_id: 'a', name: 'mac_app', args: { operation: 'activate' } }, 'x').operation).toBe('activate')
    expect(startedStep({ tool_id: 'a', name: 'tool_call', args: { calls: [{ name: 'mac_window', arguments: { operation: 'key' } }] } }, 'x')).toMatchObject({ name: 'mac_window', operation: 'key' })
    expect(read('mac_window', { calls: [{ name: 'mac_window', arguments: '{"operation":"inspect"}' }] })).toBe('inspect')
  })

  it.each([
    ['a value not on the list', 'mac_window', { operation: 'key /PRIVATE' }],
    ['an object’s own words', 'mac_window', { operation: 'constructor' }],
    ['the other tool’s operation', 'mac_app', { operation: 'key' }],
    ['another tool', 'terminal', { operation: 'open' }],
    ['a batch', 'mac_app', { calls: [{ name: 'mac_app', arguments: { operation: 'open' } }, { name: 'mac_app', arguments: { operation: 'status' } }] }],
    ['a call of another name', 'mac_app', { calls: [{ name: 'mac_window', arguments: { operation: 'open' } }] }],
    ['no arguments', 'mac_app', undefined]
  ])('leaves out %s', (_, name, args) => {
    expect(read(name, args)).toBeUndefined()
  })

  it('keeps it when the call’s end or a reload leaves it out', () => {
    const step: ToolStep = { id: 'a', name: 'mac_app', context: '', state: 'running', operation: 'open' }
    readMacOperation(step, undefined)
    expect(step.operation).toBe('open')
    const loaded = history({ role: 'tool', name: 'tool_call', tool_call_id: 'a', labels: [{ name: 'mac_app' }] })
    expect(stepsOf(loaded)[0].operation).toBeUndefined()
    keepLiveDetails(loaded, history(wrapped('mac_app', 'open', 'a')))
    // Only IDs Hermes gave are matched, so this one is.
    expect(stepsOf(loaded)[0].operation).toBe('open')
  })
})

describe('the list', () => {
  let unmount = () => {}
  afterEach(() => {
    unmount()
    vi.unstubAllGlobals()
  })
  const show = (what: React.ReactNode) => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    const page = document.body.appendChild(document.createElement('div'))
    const root = createRoot(page)
    act(() => root.render(what))
    unmount = () => {
      act(() => root.unmount())
      page.remove()
    }
    return page
  }

  it('tells six calls from history as the sequence they were', () => {
    const state = sixCalls()
    const tools = usedTools(stepsOf(state))
    expect(tools.map(({ label, count }) => [label, count])).toEqual([['Used an app on Mac', 6]])
    const page = show(<StoryList steps={stepsOf(state)} />)
    expect([...page.querySelectorAll('.story-says')].map((row) => row.textContent)).toEqual([
      'Open Helium', 'Read Helium’s window', 'Bring Helium forward', 'Press a key in Helium ×2', 'Read Helium’s window'
    ])
    expect(JSON.stringify(state.items)).not.toContain('Helium')
    expect(JSON.stringify(state.items) + page.innerHTML).not.toContain('PRIVATE')
  })

  it('says which one is running or didn’t work', () => {
    const [tool] = usedTools([
      { id: 'a', name: 'mac_app', context: '', state: 'failed', operation: 'activate' },
      { id: 'b', name: 'mac_window', context: '', state: 'running', operation: 'screenshot' }
    ])
    expect(tool.actions.map((action) => [action.label, actionNote(action)])).toEqual([['Bring app forward', 'didn’t work'], ['Take screenshot', 'now']])
  })

  it('counts a call that doesn’t say, and stays one plain row when none does', () => {
    const plain: ToolStep = { id: 'a', name: 'mac_window', context: '/PRIVATE', state: 'done' }
    expect(usedTools([plain, { ...plain, id: 'b' }])).toMatchObject([{ label: 'Used a Mac window', count: 2, actions: [] }])
    expect(usedTools([plain, { ...plain, id: 'b', operation: 'click' }])[0].actions.map(({ label }) => label)).toEqual(['Another action', 'Click'])
  })

  it('names the operation in Advanced too', () => {
    const page = show(<StepList steps={stepsOf(sixCalls()).slice(0, 2)} />)
    expect([...page.querySelectorAll('[role=listitem]')].map((row) => row.textContent)).toEqual(['appOpen app', 'windowRead window'])
  })
})
