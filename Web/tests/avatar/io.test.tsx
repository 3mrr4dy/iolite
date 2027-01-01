import type { GatewayEvent } from '@vendor/hermes/gateway-events'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it, vi } from 'vitest'
import { AgentAvatar } from '@/components/avatar/AgentAvatar'
import { IoStone } from '@/components/avatar/IoStone'
import { ioLabel, ioPresence, usesIo } from '@/components/avatar/ioPresence'
import { botAccent } from '@/features/composer/accent'
import { quietLink } from '@/gateway/linkStatus'
import type { ChatThread } from '@/model/chat/ChatThread'
import { ThreadState } from '@/model/chat/threadState'
import { contactFromProfile, parseProfileRow } from '@/model/roster/profileRow'

vi.mock('@/model/react', () => ({ useApp: () => ({ active: null }) }))
vi.mock('@/model/observable', async (original) => ({ ...await original<object>(), useModel: () => null }))

const main = contactFromProfile(parseProfileRow({ name: 'default', display_name: 'المساعد' })!)
const event = (type: string, payload: Record<string, unknown> = {}) => ({ type, session_id: 'test', payload }) as unknown as GatewayEvent
const thread = (state: ThreadState) => ({ state, isBusy: state.isRunning, needsYou: false }) as ChatThread

describe('Io in an actual roster', () => {
  it('keeps the supplied stone and eyes for the uncustomised owner, never a session', () => {
    expect(usesIo(main)).toBe(true)
    const mark = renderToStaticMarkup(<AgentAvatar contact={main} size={23} />)
    expect(mark).toContain('data-io-state="ready"')
    expect(mark).toContain('rotate(-10 50 50)')
    expect(mark).toContain('M9.1 36Q10.3 27 18.6 22.6')
    expect(mark.match(/width="11.4" height="24"/g)).toHaveLength(2)
    expect(botAccent(main.id)).toBeNull()
    expect(renderToStaticMarkup(<AgentAvatar contact={{ ...main, id: 'session:one' }} />)).not.toContain('io-stone')
    expect(renderToStaticMarkup(<AgentAvatar contact={main} picture="data:image/png;base64,AA" />)).not.toContain('io-stone')
  })

  it('keeps explicit colour, silhouette, photo and the identity of the renewals profile', () => {
    for (const name of ['default', 'renewals']) {
      const row = parseProfileRow({ name, ui_meta: { 'hermes-bots': { color: '#f47522', usualShape: 'hexagon' } } })!
      const bot = contactFromProfile(row)
      expect(usesIo(bot)).toBe(false)
      const mark = renderToStaticMarkup(<AgentAvatar contact={bot} />)
      expect(mark).toContain('data-form="hexagon"')
      expect(mark).toContain('rgb(244 117 34)')
      expect(botAccent(name, bot.tint)).toMatch(/^rgb/)
    }
    expect(usesIo({ ...main, picture: { revision: 1, isPhoto: true } })).toBe(false)
    expect(usesIo({ ...main, tint: '#868885' })).toBe(false)
    expect(usesIo({ ...main, shape: 'circle' })).toBe(false)
  })

  it('uses the six supplied expressions with no image fetch', () => {
    for (const state of ['ready', 'thinking', 'working', 'needs-approval', 'done', 'disconnected'] as const) {
      const svg = renderToStaticMarkup(<IoStone state={state} />)
      expect(svg).toContain(`data-io-state="${state}"`)
      expect(svg).toContain('aria-hidden="true"')
      expect(svg).not.toContain('<img')
    }
  })
})

describe('Io follows Hermes confirmations', () => {
  it('tracks waiting, tool activity, approvals, connection loss, recovery and a verified reply', () => {
    const state = new ThreadState()
    const chat = thread(state)
    const show = (at = 1010) => ioPresence(chat, 'idle', quietLink, at)
    expect(show()).toBe('ready')
    state.sendLocally('ابدأ')
    expect(show()).toBe('thinking')
    state.apply(event('tool.start', { name: 'read_file', tool_id: 'one' }))
    expect(show()).toBe('working')
    expect(ioPresence(chat, 'needsYou', quietLink)).toBe('needs-approval')
    expect(ioPresence(chat, 'working', { ...quietLink, applies: true, isOnline: false })).toBe('disconnected')
    state.apply(event('tool.complete', { tool_id: 'one', result: { ok: true } }))
    expect(show()).toBe('thinking')
    state.apply(event('message.complete', { status: 'complete', text: 'تم' }), 1000)
    expect(show()).toBe('done')
    expect(show(2500)).toBe('ready')
  })

  it('says a stop was asked for until Hermes confirms it, and how a lost link stands', () => {
    const state = new ThreadState()
    state.sendLocally('Begin')
    const stopping = { ...thread(state), stopping: true } as ChatThread
    expect(ioPresence(stopping, 'working', quietLink)).toBe('stopping')
    expect(ioLabel('stopping')).toBe('Stopping')
    const link = { ...quietLink, applies: true, isOnline: false }
    expect(ioLabel('disconnected', { ...link, kind: 'connecting' })).toBe('Connecting')
    expect(ioLabel('disconnected', { ...link, kind: 'offline' })).toBe('Disconnected')
    expect(ioLabel('disconnected', { ...link, hasNetwork: false })).toBe('No network')
    expect(ioLabel('done', link)).toBe('Reply complete')
  })

  it('counts a message to another Bot as work, and takes the tick back with an undo', () => {
    const state = new ThreadState()
    const show = () => ioPresence(thread(state), 'idle', quietLink, 1010)
    state.sendLocally('Ask Pantry')
    state.apply(event('tool.start', { name: 'message_agent', tool_id: 'ask', args: { target: 'pantry', message: 'Hi' } }))
    expect(show()).toBe('working')
    state.apply(event('tool.complete', { tool_id: 'ask', result: { ok: true } }))
    state.apply(event('message.complete', { status: 'complete', text: 'Sent' }), 1000)
    expect(show()).toBe('done')
    state.rewind(state.items[0].id)
    expect(show()).toBe('ready')
  })

  it.each(['denied', 'failed-tool', 'unanswered-tool', 'failed-ask', 'unanswered-ask', 'cancelled', 'interrupted', 'replay', 'stream-only', 'empty', 'error'])('never gives %s a success tick', (why) => {
    const state = new ThreadState()
    state.sendLocally('Begin')
    if (why === 'denied') state.addAnswered({ command: 'test', choice: 'deny' })
    if (why === 'failed-tool') {
      state.apply(event('tool.start', { name: 'read_file', tool_id: 'one' }))
      state.apply(event('tool.complete', { tool_id: 'one', result: { error: 'failed' } }))
    }
    if (why === 'unanswered-tool') state.apply(event('tool.start', { name: 'read_file', tool_id: 'one' }))
    if (why.endsWith('-ask')) state.apply(event('tool.start', { name: 'message_agent', tool_id: 'ask', args: { target: 'pantry', message: 'Hi' } }))
    if (why === 'failed-ask') state.apply(event('tool.complete', { tool_id: 'ask', result: { error: 'No such Bot' } }))
    if (why === 'replay') state.replayingEvents = true
    if (why === 'stream-only') state.apply(event('message.delta', { text: 'Live words' }))
    const status = ['interrupted', 'error'].includes(why) ? why : why === 'stream-only' ? undefined : 'complete'
    state.apply(event('message.complete', { status, text: why === 'empty' ? '' : 'Words', outcome: why === 'cancelled' ? 'cancelled' : undefined }), 1000)
    expect(state.confirmedReplyAt).toBeNull()
    const mood = ioPresence(thread(state), 'idle', quietLink, 1050)
    expect(mood).not.toBe('done')
    if (why === 'error') expect(mood).toBe('failed')
    if (why === 'interrupted') expect(mood).toBe('stopped')
  })
})
