/** A turn's tools as what happened (src/features/thread/workStory.ts), and the few parts of a Mac call kept for it (src/model/chat/macAct.ts). */
import { describe, expect, it } from 'vitest'
import { storySummary, workStory } from '@/features/thread/workStory'
import { readMacAct } from '@/model/chat/macAct'
import { ThreadState } from '@/model/chat/threadState'
import { startedStep } from '@/model/chat/toolSteps'
import { parseHistory, type ToolStep } from '@/model/chat/transcriptItem'

let calls = 0
const step = (name: string, more: Partial<ToolStep> = {}): ToolStep => ({ id: `s${calls++}`, name, context: '', state: 'done', ...more })
const mac = (name: string, operation: string, more: Record<string, unknown> = {}) => ({
  role: 'tool', name: 'tool_call', tool_call_id: `m${calls++}`, args: { calls: [{ name, arguments: { operation, ...more } }] }
})
const fromHistory = (...rows: object[]) => ThreadState.fromHistory(parseHistory(rows), false).items.flatMap(({ content }) => (content.kind === 'activity' ? content.steps : []))

describe('workStory', () => {
  it('keeps wrapped Mac calls in order, and joins only the same one right after itself', () => {
    const steps = fromHistory(
      mac('mac_app', 'open', { app_name: 'Helium' }), mac('mac_window', 'inspect', { bundle_id: 'net.imput.helium' }),
      mac('mac_window', 'key', { app_name: 'Helium' }), mac('mac_window', 'key', { app_name: 'Helium' }), mac('mac_window', 'inspect', { app_name: 'Helium' })
    )
    // History doesn't say how a call went, so these say what was asked.
    expect(workStory(steps).map(({ title, count, sure }) => [title, count, sure])).toEqual([
      ['Open Helium', 1, false], ['Read Helium’s window', 1, false], ['Press a key in Helium', 2, false], ['Read Helium’s window', 1, false]
    ])
    expect(storySummary(steps)).toEqual({ title: '5 steps', failed: false })
  })

  it('gives the Bot’s reason, and never what was typed, pressed or run in full', () => {
    const steps = fromHistory(
      mac('mac_window', 'type', { app_name: 'Notes', reason: 'Write the title', value: 'PRIVATE' }),
      mac('mac_window', 'press_sequence', { app_name: 'Notes', buttons: ['PRIVATE', 'PRIVATE'] }),
      mac('mac_read', '', { path: '/PRIVATE/plan.md' }), mac('mac_run', '', { command: 'npm test --token PRIVATE' })
    )
    const story = workStory(steps)
    expect(story[0]).toMatchObject({ title: 'Type in Notes', why: 'Write the title' })
    expect(story.slice(1).map(({ title }) => title)).toEqual(['Press 2 buttons in Notes', 'Read plan.md', 'Run npm test'])
    expect(JSON.stringify([steps, story])).not.toContain('PRIVATE')
  })

  it('keeps only the operation when a transcript is serialized and still names it on reload', () => {
    const [step] = fromHistory(mac('mac_window', 'fill_fields', {
      fields: [{ label: 'PRIVATE', value: 'PRIVATE' }, { label: 'PRIVATE', value: 'PRIVATE' }],
      app_name: 'Calendar', reason: 'Write the dates'
    }))
    expect(workStory([step])[0]).toMatchObject({ title: 'Fill in 2 fields in Calendar', why: 'Write the dates' })
    const saved = JSON.stringify(step)
    expect(saved).not.toMatch(/PRIVATE|Calendar|Write the dates/)
    expect(workStory([JSON.parse(saved)])[0]).toMatchObject({ title: 'Fill in a form', why: null })
  })

  it('does not use paths or a different wrapped tool as the name of the app', () => {
    const [step] = fromHistory(mac('mac_app', 'open', { app_name: '/PRIVATE/Calendar.app' }))
    const other = startedStep({ tool_id: 'b', name: 'mac_app', args: { calls: [
      { name: 'mac_window', arguments: { operation: 'open', app_name: 'PRIVATE', reason: 'PRIVATE' } }
    ] } }, 'b')
    expect(JSON.stringify(workStory([step, other]))).not.toContain('PRIVATE')
  })

  it('says what stopped a call in plain words', () => {
    const live = startedStep({ tool_id: 'a', name: 'mac_app', args: { operation: 'activate', app_name: 'Helium' } }, 'a')
    expect(workStory([live])[0]).toMatchObject({ title: 'Bringing Helium forward', state: 'running' })
    live.state = 'failed'
    readMacAct(live, undefined, { ok: false, error: 'foreground_required' })
    expect(workStory([live])[0]).toMatchObject({ title: 'Couldn’t bring Helium forward', problem: 'The app had to be in front first', state: 'failed' })
    const failed = step('terminal', { command: 'npm test', state: 'failed', exitCode: 1 })
    expect(workStory([failed])[0]).toMatchObject({ title: 'Ran npm test', problem: 'It ended with an error (1)' })
  })
})
