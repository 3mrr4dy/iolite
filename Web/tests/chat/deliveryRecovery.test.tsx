// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it } from 'vitest'
import { makeDemoGateway } from '@/demo'
import { composerState } from '@/features/composer/composerState'
import { DeliveryRecovery } from '@/features/thread/DeliveryRecovery'

let root: Root
beforeEach(() => {
  ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true
  root = createRoot(document.body.appendChild(document.createElement('div')))
})
afterEach(() => {
  act(() => root.unmount())
  document.body.replaceChildren()
})
const press = (name: string) => act(() => [...document.querySelectorAll('button')].find((item) => item.textContent === name)!.click())

it('puts the words before your draft without sending, and keeps them while you edit another message', () => {
  const gateway = makeDemoGateway({ id: 'demo-work', name: 'Work', address: 'https://hermes.example.com', signedIn: true }, Date.now(), new URLSearchParams())
  gateway.start()
  const contact = gateway.contact('atlas')!
  const thread = gateway.thread('atlas')
  const said = thread.state.items.length
  thread.deliveries = [{ id: 'lost', text: 'Book it', isHeld: false, outbox: 'unconfirmed' }]
  gateway.drafts.setText('atlas', 'My draft')
  act(() => root.render(<DeliveryRecovery gateway={gateway} contact={contact} thread={thread} />))
  const composer = composerState(gateway.id, 'atlas')
  composer.startEditing(gateway.drafts, thread.lastSent!)
  press('Put in Message Box')
  expect(thread.undelivered).toHaveLength(1)
  composer.leave()
  gateway.drafts.setText('atlas', 'My draft')
  press('Put in Message Box')
  expect(gateway.drafts.text('atlas')).toBe('Book it\n\nMy draft')
  expect(thread.undelivered).toEqual([])
  expect(thread.state.items).toHaveLength(said)
  gateway.stop()
})

it('puts the files back with the words while this page has them, and offers Send Again when only the gateway does', () => {
  const gateway = makeDemoGateway({ id: 'demo-files', name: 'Work', address: 'https://hermes.example.com', signedIn: true }, Date.now(), new URLSearchParams())
  gateway.start()
  const contact = gateway.contact('atlas')!
  const thread = gateway.thread('atlas')
  const cat = { id: 'cat', name: 'cat.png', data: new Blob(['x']) }
  const message = { id: 'lost', text: '', isHeld: false, outbox: 'unconfirmed' as const, hadFiles: true, files: [{ kind: 'image' as const, path: '/cache/cat.png' }] }
  thread.deliveries = [{ ...message, originals: [cat] }]
  gateway.drafts.setText('atlas', 'My draft')
  const show = () => act(() => root.render(<DeliveryRecovery key={String(thread.deliveries[0]?.originals)} gateway={gateway} contact={contact} thread={thread} />))
  show()
  expect(document.body.textContent).not.toContain('Send Again')
  press('Put in Message Box')
  expect(composerState(gateway.id, 'atlas').attachments).toEqual([cat])
  expect(gateway.drafts.text('atlas')).toBe('My draft')
  thread.deliveries = [message]
  show()
  expect(document.body.textContent).toContain('Send Again')
  expect(document.body.textContent).not.toContain('Put in Message Box')
  gateway.stop()
})

it('explains the earlier chat and never offers to resend its uploaded references', () => {
  const gateway = makeDemoGateway({ id: 'demo-replaced', name: 'Work', address: 'https://hermes.example.com', signedIn: true }, Date.now(), new URLSearchParams())
  gateway.start()
  try {
    const contact = gateway.contact('atlas')!
    const thread = gateway.thread('atlas')
    gateway.drafts.setText('atlas', 'Keep my draft')
    thread.storedSessionId = 'replacement'
    thread.deliveries = [{
      id: 'old', text: 'Read this', targetSession: 'original', isHeld: false, outbox: 'unconfirmed',
      hadFiles: true, files: [{ kind: 'image', path: '/cache/cat.png' }]
    }]
    act(() => root.render(<DeliveryRecovery gateway={gateway} contact={contact} thread={thread} />))
    expect(document.body.textContent).toContain('earlier chat')
    expect(document.body.textContent).toContain('attaching again')
    expect(document.body.textContent).not.toContain('Send Again')
    expect(document.body.textContent).not.toContain('Check Again')
    press('Put in Message Box')
    expect(gateway.drafts.text('atlas')).toBe('Read this\n\nKeep my draft')
    expect(composerState(gateway.id, 'atlas').attachments).toHaveLength(0)
  } finally {
    gateway.stop()
  }
})
