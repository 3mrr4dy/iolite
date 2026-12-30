// @vitest-environment jsdom
/** What the start page's Send does with files, a model and a thinking level, on a fake gateway. */
import 'fake-indexeddb/auto'
import { afterEach, expect, it, vi } from 'vitest'
import { composerState } from '@/features/composer/composerState'
import { settleProfile, startFiles, startSession } from '@/features/sessionWorkspace/startSession'
import type { Attachment } from '@/model/chat/attachment'
import { newSessionDraft } from '@/model/chat/newSession'
import { startSettings } from '@/model/chat/startSettings'
import { sessionContact, SessionWorkspace, workspaceOf } from '@/model/chat/workspace'
import { makeContact } from '@/model/contact'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { FakeLink, fakeHTTP, fakeSharedStore } from '../model/fakes'

const models: GatewayModel[] = []
let gatewayNumber = 0
afterEach(() => {
  for (const model of models.splice(0)) model.stop()
  localStorage.clear()
})

const catalogue = {
  model: 'small', provider: 'acme',
  providers: [{ slug: 'acme', name: 'Acme', models: ['small', 'big'], capabilities: { small: { reasoning_efforts: ['low', 'high'] }, big: { reasoning_efforts: ['low', 'medium'] } } }]
}

function setup() {
  const link = new FakeLink()
  const model = new GatewayModel({
    summary: { id: 'start-' + ++gatewayNumber, name: 'Work', address: 'https://hermes.example.com', signedIn: true },
    makeLink: () => link, http: fakeHTTP({}), sharedStore: fakeSharedStore()
  })
  models.push(model)
  link.set('online', null)
  model.contacts = [makeContact({ id: 'atlas', name: 'Atlas', details: { profile: 'work' } })]
  link.answers['session.create'] = () => ({ session_id: 'live', stored_session_id: 'fresh', info: { model: 'small', provider: 'acme' } })
  link.answers['prompt.submit'] = () => ({})
  link.answers['config.set'] = () => ({})
  link.answers['model.options'] = () => catalogue
  link.answers['file.attach'] = () => ({ ref_text: '@file:attachments/notes.txt' })
  const calls = (...methods: string[]) => link.sent.filter((call) => methods.includes(call.method))
  return { link, model, calls, box: composerState(model.id, sessionContact('fresh')), written: () => model.drafts.text(sessionContact('fresh')) }
}
const notes = (): Attachment => ({ id: 'notes', name: 'notes.txt', data: new Blob(['hello']) })
const yes = () => Promise.resolve(true)
const start = (model: GatewayModel, text: string, files: Attachment[], confirm: (message: string) => Promise<boolean>) =>
  startSession(model, { profile: workspaceOf(model).newProfile, message: text, words: text, files }, confirm)
const steps = ['session.create', 'file.attach', 'config.set', 'prompt.submit']
const notices = (model: GatewayModel) => JSON.stringify(model.thread(sessionContact('fresh')).state.items)

it('makes the session, then sends it the files and the words once', async () => {
  const { model, calls, box, written } = setup()
  const file = notes()
  startFiles(model).addAttachments([file])
  newSessionDraft(model).setText('لخص الملف')
  expect(calls(...steps)).toEqual([])
  expect(await start(model, 'لخص الملف', [file], yes)).toEqual({ id: 'fresh' })
  await vi.waitFor(() => expect(calls('prompt.submit')).toHaveLength(1))
  expect(calls(...steps).map((call) => call.method)).toEqual(['session.create', 'file.attach', 'prompt.submit'])
  expect(calls('prompt.submit')[0].params.text).toBe('لخص الملف\n\n@file:attachments/notes.txt')
  await vi.waitFor(() => expect([box.attachments, written()]).toEqual([[], '']))
  expect([startFiles(model).attachments, newSessionDraft(model).text]).toEqual([[], ''])
})

it('sends a file with no words', async () => {
  const { model, calls } = setup()
  const file = notes()
  startFiles(model).addAttachments([file])
  expect(await start(model, '', [file], yes)).toEqual({ id: 'fresh' })
  await vi.waitFor(() => expect(calls('prompt.submit')).toHaveLength(1))
})

it('keeps the files and the words on the start page when no session is made', async () => {
  const { link, model } = setup()
  const file = notes()
  startFiles(model).addAttachments([file])
  newSessionDraft(model).setText('Keep me')
  link.answers['session.create'] = () => { throw new Error('request timed out') }
  expect(await start(model, 'Keep me', [file], yes)).toHaveProperty('problem')
  expect([startFiles(model).attachments, newSessionDraft(model).text]).toEqual([[file], 'Keep me'])
})

it('leaves both in the session’s box when a file can’t go up', async () => {
  const { link, model, calls, box, written } = setup()
  const file = notes()
  startFiles(model).addAttachments([file])
  newSessionDraft(model).setText('Read this')
  link.answers['file.attach'] = () => { throw new Error('disk full') }
  await start(model, 'Read this', [file], yes)
  await vi.waitFor(() => expect(model.thread(sessionContact('fresh')).uploads.get('notes')).toMatchObject({ kind: 'failed' }))
  expect([box.attachments, written(), calls('prompt.submit')]).toEqual([[file], 'Read this', []])
  // Nothing is left behind to start a second session with.
  expect([startFiles(model).attachments, newSessionDraft(model).text]).toEqual([[], ''])
})

it('puts the session on the picked model and level before the message, and only that session', async () => {
  const { model, calls } = setup()
  const settings = startSettings(model, 'default')
  await settings.load()
  expect(calls('model.options')[0].params).toEqual({ profile: 'default' })
  expect([settings.model?.name, settings.isPicked]).toEqual(['small', false])
  settings.setReasoning('high')
  await settings.setModel('big', 'acme')
  // The nearest level the new model takes.
  expect(settings.model).toMatchObject({ name: 'big', reasoning: 'medium' })
  newSessionDraft(model).setText('Go')
  await start(model, 'Go', [], yes)
  await vi.waitFor(() => expect(calls('prompt.submit')).toHaveLength(1))
  expect(calls(...steps).map((call) => call.params.value ?? call.method)).toEqual(['session.create', 'big --provider acme --session', 'medium', 'prompt.submit'])
  expect([settings.model?.name, settings.isPicked]).toEqual(['small', false])
})

it.each([true, false])('asks before a pricier model (yes: %s)', async (agreed) => {
  const { link, model, calls, written } = setup()
  const settings = startSettings(model, 'default')
  await settings.load()
  await settings.setModel('big', 'acme')
  newSessionDraft(model).setText('Go')
  link.answers['config.set'] = (params) => (params.confirm_expensive_model ? {} : { confirm_required: true, confirm_message: 'Big costs more.' })
  const confirm = vi.fn(() => Promise.resolve(agreed))
  await start(model, 'Go', [], confirm)
  await vi.waitFor(() => (agreed ? expect(calls('prompt.submit')).toHaveLength(1) : expect(notices(model)).toContain('wasn’t sent')))
  expect(confirm).toHaveBeenCalledExactlyOnceWith('Big costs more.')
  expect([calls('prompt.submit').length, written()]).toEqual(agreed ? [1, ''] : [0, 'Go'])
})

it('sends nothing when the thinking level is refused', async () => {
  const { link, model, calls, written } = setup()
  startSettings(model, 'default').setReasoning('high')
  newSessionDraft(model).setText('Go')
  link.answers['config.set'] = () => { throw new Error('no') }
  await start(model, 'Go', [], yes)
  await vi.waitFor(() => expect(notices(model)).toContain('wasn’t sent'))
  expect([calls('prompt.submit'), written()]).toEqual([[], 'Go'])
})

it('uses a Bot’s profile for the one session it was picked for', async () => {
  const { model, calls } = setup()
  const space = workspaceOf(model)
  space.chooseProfile('work')
  newSessionDraft(model).setText('Go')
  await start(model, 'Go', [], yes)
  expect(calls('session.create')[0].params.profile).toBe('work')
  expect(space.newProfile).toBe('default')
})

it('goes back to the shared profile unless something waits on the other', () => {
  const { model } = setup()
  const space = workspaceOf(model)
  space.chooseProfile('work')
  newSessionDraft(model).setText('Half a thought')
  model.drafts.save()
  settleProfile(model)
  expect([space.newProfile, new SessionWorkspace(model).newProfile]).toEqual(['work', 'work'])
  newSessionDraft(model).setText('')
  startFiles(model).addAttachments([notes()])
  settleProfile(model)
  expect(space.newProfile).toBe('work')
  // A reload keeps no files, so nothing holds it there.
  expect(new SessionWorkspace(model).newProfile).toBe('default')
  startFiles(model).removeAttachment('notes')
  settleProfile(model)
  expect(space.newProfile).toBe('default')
})

it('keeps to the profile and the words of the press, whatever is picked or written before it runs', async () => {
  const { model, calls } = setup()
  const space = workspaceOf(model)
  const file = notes()
  const other = { ...notes(), id: 'other' }
  startFiles(model, 'default').addAttachments([file])
  newSessionDraft(model, 'default').setText('Said, and more since')
  space.chooseProfile('work')
  startFiles(model, 'work').addAttachments([other])
  newSessionDraft(model, 'work').setText('For work')
  expect(await startSession(model, { profile: 'default', message: 'Said', words: 'Said', files: [file] }, yes)).toEqual({ id: 'fresh' })
  await vi.waitFor(() => expect(calls('prompt.submit')).toHaveLength(1))
  expect(calls('session.create')[0].params.profile).toBe('default')
  expect(calls('prompt.submit')[0].params.text).toBe('Said\n\n@file:attachments/notes.txt')
  expect([startFiles(model, 'default').attachments, newSessionDraft(model, 'default').text]).toEqual([[], 'Said, and more since'])
  expect([startFiles(model, 'work').attachments, newSessionDraft(model, 'work').text]).toEqual([[other], 'For work'])
})

it('leaves a profile picked meanwhile for the next session, with nothing written there yet', async () => {
  const { model } = setup()
  newSessionDraft(model, 'default').setText('Go')
  workspaceOf(model).chooseProfile('work')
  await startSession(model, { profile: 'default', message: 'Go', words: 'Go', files: [] }, yes)
  expect(workspaceOf(model).newProfile).toBe('work')
})
