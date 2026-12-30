// node --test Mobile/android/tests/save.test.mjs
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import vm from 'node:vm'

const source = readFileSync(new URL('../app/src/main/assets/save.js', import.meta.url), 'utf8')

function page(fetch) {
  const window = new EventTarget()
  const document = new EventTarget()
  class Reader {
    async readAsDataURL(blob) {
      this.result = 'data:;base64,' + Buffer.from(await blob.arrayBuffer()).toString('base64')
      this.onload()
    }
  }
  let count = 0
  const URL = { createObjectURL: () => `blob:https://bot.example.ts.net/${++count}`, revokeObjectURL: () => {} }
  vm.runInNewContext(source, { window, document, URL, Blob, FileReader: Reader, fetch })
  const click = (href, download) => {
    const event = new Event('click')
    Object.defineProperty(event, 'target', { value: { closest: () => ({ href, download }) } })
    document.dispatchEvent(event)
  }
  return { window, URL, click, saver: window.usualSaver }
}

/** The app's side: opens the port, acknowledges each piece, returns the bytes or 'failed'. */
function receive(window, id) {
  const { port1, port2 } = new MessageChannel()
  const pieces = []
  const result = new Promise((resolve) => {
    port1.onmessage = ({ data }) => {
      if (data.startsWith('+')) {
        pieces.push(Buffer.from(data.slice(1), 'base64'))
        return port1.postMessage('next')
      }
      port1.close()
      resolve(data === 'done' ? Buffer.concat(pieces) : data)
    }
  })
  const event = new Event('message')
  Object.assign(event, { data: 'usual-save:' + id, ports: [port2] })
  window.dispatchEvent(event)
  return result
}

test('a blob revoked while the person picks a place still saves whole, with its name', async () => {
  const { window, URL, click, saver } = page()
  const bytes = Buffer.alloc(1_000_000, 'usual bot ')
  const url = URL.createObjectURL(new Blob([bytes], { type: 'text/plain' }))
  click(url, 'chat.txt')
  assert.deepEqual({ ...saver.claim('1', url) }, { name: 'chat.txt', type: 'text/plain' })
  URL.revokeObjectURL(url)
  assert.equal(saver.begin('1'), true)
  assert.deepEqual(await receive(window, '1'), bytes)
})

test('a revoked blob nobody clicked, and an unknown save, are refused', () => {
  const { URL, saver } = page()
  const url = URL.createObjectURL(new Blob(['x']))
  URL.revokeObjectURL(url)
  assert.equal(saver.claim('1', url), null)
  assert.equal(saver.begin('1'), false)
})

test('a file the server won’t give reports a failure', async () => {
  const { window, saver } = page(async () => ({ ok: false, status: 404 }))
  saver.claim('1', 'https://bot.example.ts.net/file')
  saver.begin('1')
  assert.equal(await receive(window, '1'), 'failed')
})
