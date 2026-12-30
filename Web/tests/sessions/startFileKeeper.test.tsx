// @vitest-environment jsdom
/** The start page's files through a reload, on a fake gateway and a fake IndexedDB. */
import 'fake-indexeddb/auto'
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { composerState } from '@/features/composer/composerState'
import { NewSession } from '@/features/sessionWorkspace/NewSession'
import { StartFileKeeper } from '@/features/sessionWorkspace/startFileKeeper'
import { startFileStore, StartFileStore } from '@/features/sessionWorkspace/startFileStore'
import { startFiles, startSession } from '@/features/sessionWorkspace/startSession'
import type { AppModel } from '@/model/AppModel'
import type { Attachment } from '@/model/chat/attachment'
import { newSessionDraft } from '@/model/chat/newSession'
import { startDraftKey, workspaceOf } from '@/model/chat/workspace'
import { makeContact } from '@/model/contact'
import { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'
import { offlineCache } from '@/model/offline/OfflineCache'
import { AppProvider } from '@/model/react'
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
  box().addAttachments([file('fits', '1234'), file('no room', '1234'), file('huge', '12345678'), file('Voice note.m4a', '1')])
  await store.settled()
  const unkept = ['no room', 'huge', 'Voice note.m4a']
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
  await startFileStore.put({ gatewayId: id, profile: 'work' }, file('Voice note.m4a'), true)
  const { page, button, click } = await show(model)
  await vi.waitFor(() => expect(button('Remove a.txt')).toBeDefined())
  expect(workspaceOf(model).newProfile).toBe('work')
  expect(page.querySelector('[role=alert]')?.textContent).toContain('Voice note.m4a couldn’t be restored. Add it again')
  expect(page.querySelector('[aria-label="Ways to start"]')).toBeNull()
  await click('Dismiss')
  expect(page.querySelector('[role=alert]')).toBeNull()
  await act(async () => {
    await startSession(model, { profile: 'work', message: 'Go', words: 'Go', files: startFiles(model, 'work').attachments }, async () => true)
  })
  expect(await startFileStore.read(id)).toEqual([])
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
