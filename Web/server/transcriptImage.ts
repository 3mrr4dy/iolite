import { createHash } from 'node:crypto'
import type { GatewaySession } from './gateway.js'

const maxBytes = 16 * 1024 * 1024
const cache = '/opt/data/cache/images/'
const upload = /^\/opt\/data\/cache\/documents\/native-inputs\/([a-f0-9]{64})\/(upload_[A-Za-z0-9_-]{1,128}\.(?:png|jpe?g|gif|webp|bmp|heic))$/i
const screenshot = /^\/Users\/[^/\0\r\n]+\/Pictures\/Screenshots\/[^/\0\r\n]+\.png$/
// Compatibility for previously shared temporary screenshots. The lookup is
// an opaque cache key for an explicit import, never a read from a client's disk.
const temporaryScreenshot = /^\/(?:private\/)?tmp\/[^/\\\0\r\n]{1,240}\.png$/i
const sha = (value: string | Buffer) => createHash('sha256').update(value).digest('hex')

// SSH workspaces can't see the gateway's nested native inputs. Only reuse the
// flat cache copy if its contents match the original immutable upload ID.
// Old Mac links can name an explicitly imported alias, never a new local read.
export async function transcriptImage(
  gateway: Pick<GatewaySession, 'fetch'>, route: string, search: URLSearchParams, signal: AbortSignal
): Promise<Response | undefined> {
  if (route !== '/api/fs/download' && route !== '/api/fs/read-data-url') return
  const query = new URLSearchParams(search)
  for (const key of query.keys()) {
    if (!['path', 'profile', 'session_id'].includes(key) || query.getAll(key).length !== 1) return
  }
  if ((query.get('profile') ?? 'default') !== 'default') return
  const path = query.get('path') ?? ''
  const match = upload.exec(path)
  if (match) query.set('path', cache + match[2])
  else if (screenshot.test(path) || temporaryScreenshot.test(path)) {
    query.set('path', cache + 'iolite-mac-' + sha(path.normalize('NFC').replace(/[\u202f\u00a0]/g, ' ')) + '.png')
  } else return

  const result = await gateway.fetch('/api/fs/download?' + query, { method: 'GET', signal })
  const mime = result.headers.get('content-type')?.split(';')[0]
  const size = Number(result.headers.get('content-length'))
  if (result.status !== 200 || !mime || !/^image\/(png|jpeg|gif|webp|bmp|heic)$/.test(mime) ||
    !(size > 0 && size <= maxBytes)) {
    await result.body?.cancel()
    return
  }
  const bytes = Buffer.from(await result.arrayBuffer())
  if (size !== bytes.length || (match && sha(bytes) !== match[1].toLowerCase())) return
  const headers = { 'cache-control': 'private, no-store' }
  if (route === '/api/fs/read-data-url') {
    return Response.json({ dataUrl: 'data:' + mime + ';base64,' + bytes.toString('base64') }, { headers })
  }
  return new Response(bytes, { headers: { ...headers, 'content-type': mime, 'content-length': String(size) } })
}
