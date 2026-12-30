import { describe, expect, it } from 'vitest'
import { CanonicalProtocol } from '@/gateway/canonical'
import { answerWords, subjectLabel } from '@/model/chat/answeredApproval'
import { waitingAsk } from '@/model/chat/approvalWords'
import { foregroundWhy, parseApproval } from '@/model/chat/prompts'

const prompt = {
  kind: 'approval',
  prompt_id: 'p1',
  execution_generation: 3,
  command: 'Bring “Helium” to the front\nnet.imput.helium',
  description: 'Click in the window\nOpen the settings page',
  why: foregroundWhy,
  choices: ['once', 'deny', 'session', 'always']
}
const canonical = (fields: object = {}) => parseApproval(new CanonicalProtocol().request({ ...prompt, ...fields }, 'local-1')!)
const legacy = (fields: object = {}) => parseApproval({ id: 'srq-1', method: 'approval', params: { ...prompt, kind: undefined, session_id: 'local-1', ...fields } })

describe('an app asked to the front', () => {
  it.each([['canonical', canonical], ['legacy', legacy]])('is read from the %s protocol', (_, parse) => {
    expect(parse()).toMatchObject({
      kind: 'app', command: 'Helium', bundle: 'net.imput.helium', sessionId: 'local-1',
      description: prompt.description, choices: prompt.choices
    })
  })

  it.each([
    ['no marker', { why: undefined }],
    ['the marker inside other words', { why: `Manual approval: ${foregroundWhy}` }],
    ['the marker as a description only', { why: 'Manual approval', description: foregroundWhy }],
    ['a command after it', { command: `${prompt.command}\nrm -rf ~` }],
    ['a command before it', { command: `rm -rf ~; ${prompt.command}` }],
    ['a command as the identifier', { command: 'Bring “Helium” to the front\nrm -rf ~' }],
    ['a name that closes its quotes', { command: 'Bring “A” “B” to the front\nnet.id' }],
    ['a hidden mark in the name', { command: 'Bring “A\u202Eb” to the front\nnet.id' }]
  ])('stays a command with its full text: %s', (_, fields) => {
    for (const parse of [canonical, legacy]) {
      const approval = parse(fields)!
      expect(approval.kind).toBe('command')
      expect(approval.command).toBe({ ...prompt, ...fields }.command)
    }
  })

  it('never stands in for another kind of request', () => {
    expect(canonical({ approval_kind: 'schedule' })?.kind).toBe('command')
    expect(legacy({ kind: 'schedule' })?.kind).toBe('command')
    expect(legacy({ kind: 'network', host: 'example.com' })?.kind).toBe('site')
  })

  it('is named for the task, not the chat', () => {
    const answer = { command: 'Helium', choice: 'session', subject: 'app' } as const
    expect([subjectLabel(answer), answerWords(answer)]).toEqual(['App to the front', 'Allowed for the task'])
    expect(waitingAsk(canonical()!, true)).toBe('Wants to bring “Helium” to the front')
    expect(waitingAsk(canonical()!, false, 'Forge')).toBe('Forge wants to bring an app to the front')
  })
})
