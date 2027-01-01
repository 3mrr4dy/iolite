// @vitest-environment jsdom
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import { expect, it, vi } from 'vitest'

const source = readFileSync('private/login.html', 'utf8')

function form(next: string, statuses: number[]) {
  const page = new DOMParser().parseFromString(source, 'text/html')
  const replace = vi.fn()
  const fetch = vi.fn(async () => new Response(null, { status: statuses.shift() ?? 500 }))
  runInNewContext(page.querySelector('script')!.textContent!, {
    document: page, navigator: { language: 'ar-EG' }, location: { search: '?next=' + encodeURIComponent(next), replace },
    fetch, URLSearchParams, AbortSignal, window: { addEventListener: vi.fn() }
  })
  const password = page.querySelector<HTMLInputElement>('#password')!
  page.querySelector<HTMLInputElement>('#username')!.value = 'demo'
  password.value = 'test-fixture'
  const send = () => page.querySelector('form')!.onsubmit!(new Event('submit') as SubmitEvent)
  return { page, send, password, replace, fetch }
}

it('opens only a local conversation after the guarded session is confirmed', async () => {
  const path = '/g/one/sessions/@main:test'
  const { page, send, password, replace, fetch } = form(path, [200, 200])
  expect(page.documentElement.dir).toBe('rtl')
  page.querySelector<HTMLButtonElement>('#language')!.click()
  expect(page.documentElement.dir).toBe('ltr')
  await Promise.all([send(), send()])
  expect(fetch).toHaveBeenCalledTimes(2)
  expect(fetch).toHaveBeenNthCalledWith(1, '/auth/password-login', expect.objectContaining({ method: 'POST', credentials: 'same-origin', redirect: 'error' }))
  expect(fetch).toHaveBeenNthCalledWith(2, '/api/app', expect.objectContaining({ cache: 'no-store' }))
  expect(replace).toHaveBeenCalledWith(path)
  expect(password.value).toBe('')
})

it.each(['//other.example', '/g/one/c/../../login', '/g/x/c/y?private=true', 'https://other.example/'])('ignores a non-chat return address %s', async (path) => {
  const { send, replace } = form(path, [200, 200])
  await send()
  expect(replace).toHaveBeenCalledWith('/')
})

it.each([[401], [429], [200, 401], [502]])('keeps the form open after a failed sign-in or unconfirmed cookie', async (...statuses) => {
  const { send, page, replace } = form('/', statuses)
  await send()
  expect(replace).not.toHaveBeenCalled()
  expect(page.querySelector('#error')!.textContent).not.toBe('')
  expect(page.querySelector<HTMLButtonElement>('#submit')!.disabled).toBe(false)
})
