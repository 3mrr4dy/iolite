// @vitest-environment jsdom
/** The start page's files through a reload, on a fake gateway and a fake IndexedDB. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { MemoryRouter } from 'react-router'
import { Composer } from '@/features/composer/Composer'
import { composerState } from '@/features/composer/composerState'
import { NewSession } from '@/features/sessionWorkspace/NewSession'
import { chatFiles, StartFileKeeper } from '@/features/sessionWorkspace/startFileKeeper'
import { startFileStore, StartFileStore } from '@/features/sessionWorkspace/startFileStore'
import { startFiles, startSession } from '@/features/sessionWorkspace/startSession'
import { ShellProvider, type ShellUI } from '@/features/shell/ShellContext'
import type { AppModel } from '@/model/AppModel'
import type { Attachment } from '@/model/chat/attachment'
import { newSessionDraft } from '@/model/chat/newSession'
import { sessionContact, startDraftKey, workspaceOf } from '@/model/chat/workspace'
import { makeContact } from '@/model/contact'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'
import { offlineCache } from '@/model/offline/OfflineCache'
import { AppProvider } from '@/model/react'
import { voiceServices } from '@/model/voice/services'
import type { GatewayTranscriber } from '@/model/voice/transcription'
import { VoiceNoteRecorder } from '@/model/voice/voiceNoteRecorder'
import { FakeLink, fakeHTTP, fakeSharedStore } from '../model/fakes'

vi.hoisted(() => {
  window.matchMedia = ((query: string) => ({ matches: query === '(pointer: fine)', addEventListener() {}, removeEventListener() {} })) as unknown as typeof window.matchMedia
})

let n = 0
let id: string
let store: StartFileStore
const keepers: StartFileKeeper[] = []
const undo: Array<() => void> = []
beforeEach(() => {
  id = 'keep-' + ++n
  store = new StartFileStore('test-' + n)
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
})
afterEach(() => {
  for (const run of undo.splice(0).reverse()) run()
  for (const keeper of keepers.splice(0)) keeper.close()
  document.body.replaceChildren()
  localStorage.clear()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
  vi.useRealTimers()
})

const file = (name: string, text = name): Attachment => ({ id: 'id ' + name, name, data: new Blob([text], { type: 'text/plain' }) })
const box = (profile = 'default', gateway = id) => composerState(gateway, startDraftKey(profile))
const names = (profile = 'default', gateway = id) => box(profile, gateway).attachments.map((item) => item.name)
async function open(gateway = id, from: StartFileStore = store) {
  const keeper = new StartFileKeeper(gateway, from)
  keepers.push(keeper)
  keeper.follow('default')
  keeper.follow('work')
  await keeper.start()
  return keeper
}
/** The page goes, with what it held in memory. */
async function reload(gateway = id, from: StartFileStore = store) {
  await from.settled()
  for (const keeper of keepers.splice(0)) keeper.close()
  for (const profile of ['default', 'work']) box(profile, gateway).sent([...box(profile, gateway).attachments])
  return open(gateway, from)
}

it('brings files back whole after a reload, each on its own profile and gateway', async () => {
  await open()
  box().addAttachments([{ ...file('تقرير.txt', 'مرحبا'), notes: ['1: here'] }])
  box('work').addAttachments([file('b.txt')])
  const keeper = await reload()
  expect([names(), names('work')]).toEqual([['تقرير.txt'], ['b.txt']])
  const [back] = box().attachments
  expect([await back.data.text(), back.data.type, back.notes]).toEqual(['مرحبا', 'text/plain', ['1: here']])
  expect([keeper.lostNames('default'), keeper.unkeptNames('default'), keeper.isReading]).toEqual([[], [], false])
  await open(id + '-other')
  expect(names('default', id + '-other')).toEqual([])
})

it('keeps the files in a chat’s box too, apart from the start page’s', async () => {
  const chat = composerState(id, 'session:s1')
  let keeper = await open()
  keeper.follow(chatFiles('session:s1'))
  chat.addAttachments([file('plan.txt'), { ...file('huge.mov'), data: { size: StartFileStore.maxBytes + 1, type: '' } as Blob }])
  await store.settled()
  // The page goes: only what's in the store comes back.
  keeper.close()
  chat.sent([...chat.attachments])
  keeper = await reload()
  expect([chat.attachments.map((item) => item.name), names(), keeper.resume]).toEqual([['plan.txt'], [], null])
  expect(keeper.lostNames(chatFiles('session:s1'))).toEqual(['huge.mov'])
  chat.sent([...chat.attachments])
  await store.settled()
  expect((await store.read(id))?.map((item) => item.name)).toEqual(['huge.mov'])
})

it('brings a voice note back whole, to be heard again', async () => {
  await open()
  const note = { ...file('Voice note.m4a', 'sound'), data: new Blob(['sound'], { type: 'audio/mp4' }), seconds: 3.2 }
  box().addAttachments([note])
  const keeper = await reload()
  const [back] = box().attachments
  expect([keeper.lostNames('default'), back.name, back.seconds, back.data.type, await back.data.text()]).toEqual([[], 'Voice note.m4a', 3.2, 'audio/mp4', 'sound'])
  const heard = vi.fn(async (_audio: Uint8Array, _type: string, _profile: string | null) => 'Buy milk')
  const recorder = new VoiceNoteRecorder()
  recorder.hearWith({ transcribe: heard } as unknown as GatewayTranscriber, 'tutor')
  recorder.adopt([back, file('Voice note.ogg')])
  recorder.adopt([back])
  expect(await recorder.message('For later', [back])).toBe('For later\n\nVoice note transcript: “Buy milk”')
  expect(heard.mock.calls.map(([, type, profile]) => [type, profile])).toEqual([['audio/mp4', 'tutor']])
  // Put back in the box from a message that had its words.
  expect(await recorder.message('Voice note transcript: “Buy milk”', [back])).toBe('Voice note transcript: “Buy milk”')
})

it('moves every box of a renamed Bot with its files, read or not, and no other’s', async () => {
  const boxes = ['work', chatFiles('work'), chatFiles('session:@work:s1'), 'default', chatFiles('workshop')]
  const keeper = await open()
  for (const profile of boxes) await store.put({ gatewayId: id, profile }, file(profile + '.txt'))
  await store.put({ gatewayId: id + '-other', profile: 'work' }, file('b.txt'))
  box('work').addAttachments([file('shown.txt')])
  const chat = composerState(id, 'work')
  keeper.follow(chatFiles('work'))
  chat.addAttachments([file('new.txt', 'new')])
  keeper.rename('work', 'studio')
  expect([names('work'), names('studio'), chat.attachments, composerState(id, 'studio').attachments.map((item) => item.name)]).toEqual([[], ['shown.txt'], [], ['new.txt']])
  const kept = async (gateway = id) => (await store.read(gateway))!.map((item) => [item.profile, item.name, !!item.file]).sort()
  expect(await kept()).toEqual([
    ['studio', 'work.txt', true], ['studio', 'shown.txt', true],
    [chatFiles('studio'), chatFiles('work') + '.txt', true], [chatFiles('studio'), 'new.txt', true],
    [chatFiles('session:@studio:s1'), chatFiles('session:@work:s1') + '.txt', true],
    ['default', 'default.txt', true], [chatFiles('workshop'), chatFiles('workshop') + '.txt', true]
  ].sort())
  expect(await kept(id + '-other')).toEqual([['work', 'b.txt', true]])
  // Still followed under its new name.
  composerState(id, 'studio').removeAttachment('id new.txt')
  expect((await kept()).map(([, name]) => name)).not.toContain('new.txt')
})

it('follows a rename that comes while the files are being read', async () => {
  await store.put({ gatewayId: id, profile: chatFiles('scout') }, file('plan.txt'))
  const keeper = new StartFileKeeper(id, store)
  keepers.push(keeper)
  const reading = keeper.start()
  keeper.rename('scout', 'finder')
  await reading
  expect([composerState(id, 'scout'), composerState(id, 'finder')].map((item) => item.attachments.length)).toEqual([0, 1])
})

it('follows the gateway’s own news of a Bot renamed or gone, with no box on screen', async () => {
  const model = setup()
  await model.start()
  await startFileStore.put({ gatewayId: id, profile: chatFiles('atlas') }, file('plan.txt'))
  model.moveAgent('atlas', 'finder')
  await startFileStore.settled()
  expect((await startFileStore.read(id))?.map((item) => item.profile)).toEqual([chatFiles('finder')])
  model.forgetAgent('finder')
  await startFileStore.settled()
  expect(await startFileStore.read(id)).toEqual([])
})

it('deletes what is removed or sent, on a profile not on screen too', async () => {
  await open()
  box().addAttachments([file('a.txt'), file('b.txt')])
  box('work').addAttachments([file('c.txt')])
  box().removeAttachment('id a.txt')
  box('work').sent(box('work').attachments)
  await store.settled()
  expect((await store.read(id))?.map((item) => item.name)).toEqual(['b.txt'])
})

it('keeps the edited copy of a file', async () => {
  await open()
  box().addAttachments([file('paste.txt', 'one')])
  box().replaceAttachment(file('paste.txt', 'two'))
  await reload()
  expect(await box().attachments[0].data.text()).toBe('two')
})

it('names what can’t be kept, before the reload and after it, until told', async () => {
  let keeper = await open()
  vi.spyOn(StartFileStore, 'maxBytes', 'get').mockReturnValue(6)
  box().addAttachments([file('fits', '1234'), file('no room', '1234'), file('huge', '12345678')])
  await store.settled()
  const unkept = ['no room', 'huge']
  await vi.waitFor(() => expect(keeper.unkeptNames('default')).toEqual(unkept))
  keeper = await reload()
  expect([names(), keeper.lostNames('default').sort()]).toEqual([['fits'], [...unkept].sort()])
  keeper.forgetLost('default')
  keeper = await reload()
  expect([names(), keeper.lostNames('default')]).toEqual([['fits'], []])
})

it('names a file whose bytes went missing', async () => {
  await open()
  vi.spyOn(Blob.prototype, 'arrayBuffer').mockRejectedValue(new DOMException('gone', 'NotReadableError'))
  vi.spyOn(console, 'warn').mockImplementation(() => undefined)
  box().addAttachments([file('cut short.txt')])
  expect((await reload()).lostNames('default')).toEqual(['cut short.txt'])
  // Never a name in the console.
  expect(JSON.stringify(vi.mocked(console.warn).mock.calls)).not.toContain('cut short')
})

it('lets files go after a week', async () => {
  await store.put({ gatewayId: id, profile: 'default' }, file('old.txt'))
  expect(await store.read(id, Date.now() + StartFileStore.maxAgeMs + 1000)).toEqual([])
  expect(await store.read(id)).toEqual([])
})

it('says so when the browser keeps nothing, and still takes files', async () => {
  vi.stubGlobal('indexedDB', undefined)
  const keeper = new StartFileKeeper(id, new StartFileStore('none'))
  keepers.push(keeper)
  keeper.follow('default')
  await keeper.start(true)
  expect([keeper.isReading, keeper.readFailed]).toEqual([false, true])
  box().addAttachments([file('a.txt')])
  await vi.waitFor(() => expect(keeper.unkeptNames('default')).toEqual(['a.txt']))
})

it('doesn’t hold Send for storage that never answers', async () => {
  vi.useFakeTimers()
  vi.spyOn(store, 'read').mockReturnValue(new Promise(() => undefined))
  const keeper = new StartFileKeeper(id, store)
  keepers.push(keeper)
  void keeper.start(true)
  expect(keeper.isReading).toBe(true)
  await vi.advanceTimersByTimeAsync(StartFileKeeper.readMs)
  expect([keeper.isReading, keeper.readFailed]).toEqual([false, true])
})

function setup() {
  const link = new FakeLink()
  const model = new GatewayModel({
    summary: { id, name: 'Work', address: 'https://hermes.example.com', signedIn: true },
    makeLink: () => link, http: fakeHTTP({}), sharedStore: fakeSharedStore()
  })
  undo.push(() => model.stop())
  link.set('online', null)
  model.contacts = [makeContact({ id: 'atlas', name: 'Atlas', details: { profile: 'work' } })]
  link.answers['session.create'] = () => ({ session_id: 'live', stored_session_id: 'fresh' })
  link.answers['prompt.submit'] = () => ({})
  link.answers['file.attach'] = () => ({ ref_text: '@file:a.txt' })
  link.answers['model.options'] = () => ({})
  workspaceOf(model).loadedOn = model.connection
  return model
}
async function show(gateway: GatewayModel, onStart = vi.fn(async () => undefined)) {
  const page = document.body.appendChild(document.createElement('div'))
  const root = createRoot(page)
  undo.push(() => act(() => root.unmount()))
  const observable = { subscribe: () => () => undefined, snapshot: () => 0 }
  const app = { ...observable, gateways: [], active: gateway } as unknown as AppModel
  const draw = () => act(async () => root.render(
    <AppProvider app={app}><TooltipProvider><main><NewSession gateway={gateway} phone={false} recent={[]} problem={null} onEdit={() => undefined} onStart={onStart} onSelect={() => undefined} onOpenTab={() => undefined} /></main></TooltipProvider></AppProvider>
  ))
  await draw()
  const button = (text: string) => [...document.querySelectorAll('button')].find((item) => item.textContent === text || item.ariaLabel === text || item.getAttribute('aria-label') === text)
  return { page, onStart, button, field: () => page.querySelector('textarea')!, click: (text: string) => act(async () => button(text)!.click()) }
}

it('shows restored files on the profile they wait on, and what to add again, and deletes them once sent', async () => {
  const model = setup()
  await startFileStore.put({ gatewayId: id, profile: 'work' }, file('a.txt'))
  await startFileStore.put({ gatewayId: id, profile: 'work' }, { ...file('huge.mov'), data: { size: StartFileStore.maxBytes + 1, type: '' } as Blob })
  const { page, button, click } = await show(model)
  await vi.waitFor(() => expect(button('Remove a.txt')).toBeDefined())
  expect(workspaceOf(model).newProfile).toBe('work')
  expect(page.querySelector('[role=alert]')?.textContent).toContain('huge.mov couldn’t be restored. Add it again')
  expect(page.querySelector('[aria-label="Ways to start"]')).toBeNull()
  await click('Dismiss')
  expect(page.querySelector('[role=alert]')).toBeNull()
  await act(async () => {
    await startSession(model, { profile: 'work', message: 'Go', words: 'Go', files: startFiles(model, 'work').attachments }, async () => true)
  })
  expect(await startFileStore.read(id)).toEqual([])
})

it('hears a restored voice note again by its Bot, once the gateway is there, and shows it', async () => {
  const model = setup()
  const link = model.onlineLink as unknown as FakeLink
  await model.start()
  link.set('offline', null)
  const heard = vi.spyOn(voiceServices(model).transcriber, 'transcribe').mockResolvedValue('Buy milk')
  await startFileStore.put({ gatewayId: id, profile: 'work' }, { ...file('Voice note.m4a'), seconds: 65 })
  await show(model)
  await vi.waitFor(() => expect(document.querySelector('[aria-label^="Voice note, 1:05"]')).not.toBeNull())
  expect(heard).not.toHaveBeenCalled()
  await act(async () => link.set('online', null))
  await vi.waitFor(() => expect(document.querySelector('[aria-label="Voice note, 1:05. “Buy milk”"]')).not.toBeNull())
  expect(heard.mock.calls.map((call) => call[2])).toEqual(['work'])
})

it('keeps a new session’s first files in its own box when they couldn’t go up', async () => {
  const model = setup()
  model.onlineLink!.request = vi.fn(async (method: string) => {
    if (method === 'session.create') return { session_id: 'live', stored_session_id: 'fresh' }
    throw new Error('disk full')
  }) as never
  startFiles(model).addAttachments([file('a.txt')])
  await startSession(model, { profile: 'default', message: 'Go', words: 'Go', files: startFiles(model).attachments }, async () => true)
  await vi.waitFor(async () => expect(await startFileStore.read(id)).toMatchObject([{ profile: chatFiles(sessionContact('fresh')), name: 'a.txt', file: { name: 'a.txt' } }]))
})

it('puts a session’s files back in its message box after a reload', async () => {
  const model = setup()
  const contact = sessionContact('fresh')
  model.sessionContacts.set(contact, makeContact({ id: contact, name: 'Report', chatId: 'fresh' }))
  model.thread(contact).phase = 'ready'
  await startFileStore.put({ gatewayId: id, profile: chatFiles(contact) }, file('plan.txt'))
  const root = createRoot(document.body.appendChild(document.createElement('div')))
  undo.push(() => act(() => root.unmount()))
  const app = { subscribe: () => () => undefined, snapshot: () => 0, gateways: [model], active: model, gateway: () => model } as unknown as AppModel
  await act(async () => root.render(
    <MemoryRouter><AppProvider app={app}><TooltipProvider><ShellProvider value={{ isPhone: false } as ShellUI}><Composer gatewayId={id} contactId={contact} /></ShellProvider></TooltipProvider></AppProvider></MemoryRouter>
  ))
  await vi.waitFor(() => expect(document.querySelector('[aria-label="Remove plan.txt"]')).not.toBeNull())
})

it('deletes a gateway’s files at sign-out, and no other’s', async () => {
  const model = setup()
  await show(model)
  await act(async () => startFiles(model).addAttachments([file('a.txt')]))
  await startFileStore.put({ gatewayId: id + '-other', profile: 'default' }, file('b.txt'))
  expect((await startFileStore.read(id))?.length).toBe(1)
  await act(async () => GatewayStore.wipe(id, offlineCache))
  expect([await startFileStore.read(id), (await startFileStore.read(id + '-other'))?.length]).toEqual([[], 1])
})

it('offers three ways to start that send nothing, and steps aside for words or files', async () => {
  const model = setup()
  const { page, field, click, button, onStart } = await show(model)
  const actions = () => page.querySelector('[aria-label="Ways to start"]')
  expect([...actions()!.querySelectorAll('button')].map((item) => item.textContent)).toEqual(['Attach files', 'Saved prompts', 'Plan a task'])
  await click('Plan a task')
  expect([field().value, document.activeElement === field(), field().selectionEnd, actions()]).toEqual(['Help me plan ', true, 'Help me plan '.length, null])
  // The Return that pressed it, still held.
  await act(async () => void field().dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', repeat: true, bubbles: true, cancelable: true })))
  expect(onStart).not.toHaveBeenCalled()
  await act(async () => newSessionDraft(model).setText(''))
  await click('Saved prompts')
  expect(document.querySelector('[role=dialog]')).not.toBeNull()
  await act(async () => void document.querySelector('[role=dialog]')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })))
  await vi.waitFor(() => expect(document.activeElement).toBe(field()))
  const picker = page.querySelector<HTMLInputElement>('input[type=file]:not([accept])')!
  const input = [...page.querySelectorAll<HTMLInputElement>('input[type=file]')].at(-1) ?? picker
  Object.defineProperty(input, 'files', { value: [new File(['x'], 'صورة.txt')] })
  Object.defineProperty(input, 'value', { value: '', writable: true })
  await act(async () => void input.dispatchEvent(new Event('change', { bubbles: true })))
  await vi.waitFor(() => expect(button('Remove صورة.txt')).toBeDefined())
  expect([actions(), document.activeElement === field(), onStart.mock.calls.length]).toEqual([null, true, 0])
})
