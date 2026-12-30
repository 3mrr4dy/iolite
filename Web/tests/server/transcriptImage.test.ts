import { createHash } from 'node:crypto'
import { expect, it, vi } from 'vitest'
import { transcriptImage } from '../../server/transcriptImage'

const digest = createHash('sha256').update('image').digest('hex')
const path = '/opt/data/cache/documents/native-inputs/' + digest + '/upload_01ab.png'
const signal = new AbortController().signal
const fetch = vi.fn(async () => new Response('image', { headers: { 'content-type': 'image/png', 'content-length': '5' } }))
const get = (params: URLSearchParams, route = '/api/fs/download') => transcriptImage({ fetch }, route, params, signal)

it('serves the same bytes through both clients in the original session', async () => {
  const params = new URLSearchParams({ path, session_id: 'a', profile: 'default' })
  expect(await (await get(params))?.text()).toBe('image')
  expect(fetch).toHaveBeenCalledWith('/api/fs/download?path=%2Fopt%2Fdata%2Fcache%2Fimages%2Fupload_01ab.png&session_id=a&profile=default', { method: 'GET', signal })
  expect(await (await get(params, '/api/fs/read-data-url'))?.json()).toEqual({ dataUrl: 'data:image/png;base64,aW1hZ2U=' })
  expect(await get(new URLSearchParams({ path: path.replace(digest, '0'.repeat(64)) }))).toBeUndefined()
})

it('only checks an imported alias for a legacy screenshot with an ordinary or narrow space', async () => {
  fetch.mockClear()
  for (const space of [' ', '\u202f']) {
    await get(new URLSearchParams({ path: '/Users/a/Pictures/Screenshots/Test' + space + 'PM.png' }))
  }
  expect(fetch.mock.calls[0]).toEqual(fetch.mock.calls[1])
  expect(fetch).toHaveBeenCalledWith(expect.stringMatching(/cache%2Fimages%2Fiolite-mac-[0-9a-f]{64}\.png$/), expect.anything())
})

it('does not retry unrelated paths, different profiles, ambiguous or ticketed requests', async () => {
  fetch.mockClear()
  for (const extra of ['&profile=x', '&ticket=z', '&path=x', '&profile=default&profile=x']) {
    await get(new URLSearchParams('path=' + path + extra))
  }
  await get(new URLSearchParams({ path }), '/api/fs/stat')
  await get(new URLSearchParams({ path: path.replace('upload_', '../') }))
  await get(new URLSearchParams({ path: '/Users/a/private.png' }))
  expect(fetch).not.toHaveBeenCalled()
})

it('only resolves a pre-imported temporary capture using its exact alias', async () => {
  fetch.mockClear()
  const capture = '/tmp/example capture.png'
  const alias = createHash('sha256').update(capture).digest('hex')
  expect(await (await get(new URLSearchParams({ path: capture })))?.text()).toBe('image')
  expect(fetch).toHaveBeenCalledWith('/api/fs/download?path=%2Fopt%2Fdata%2Fcache%2Fimages%2Fiolite-mac-' + alias + '.png', { method: 'GET', signal })
  fetch.mockClear()
  for (const path of ['/tmp/../a.png', '/tmp/sub/a.png', '/tmp/a.pdf', '/tmp/a.png\n', '/tmp/a\\b.png']) {
    expect(await get(new URLSearchParams({ path }))).toBeUndefined()
  }
  expect(await get(new URLSearchParams({ path: capture, profile: 'other' }))).toBeUndefined()
  expect(fetch).not.toHaveBeenCalled()
  fetch.mockResolvedValueOnce(new Response(null, { status: 404 }))
  expect(await get(new URLSearchParams({ path: capture }))).toBeUndefined()
})
