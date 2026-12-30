// Saving files. A web view can't download a `blob:` address, which is how the page saves nearly
// everything, and the page's own policy (`connect-src 'self'`) stops us fetching one. So this keeps
// each Blob beside its address until the page revokes it. FileSaver.java runs it in the saved
// server's page, and gets the bytes over a message port it opens for one file. Nothing here can
// call the app.
(() => {
  if (window.usualSaver) return
  const PIECE = 384 * 1024
  const blobs = new Map()
  const held = new Map()
  let clicked = null

  const create = URL.createObjectURL
  const revoke = URL.revokeObjectURL
  URL.createObjectURL = (object) => {
    const url = create.call(URL, object)
    if (object instanceof Blob) blobs.set(url, object)
    return url
  }
  URL.revokeObjectURL = (url) => {
    blobs.delete(url)
    revoke.call(URL, url)
  }
  // The web view reports a download without its `download` name.
  document.addEventListener('click', (event) => {
    const link = event.target?.closest?.('a[download]')
    if (link) clicked = { url: link.href, name: link.download, blob: blobs.get(link.href) }
  }, true)

  const encode = (blob) => new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(',') + 1))
    reader.onerror = () => reject(reader.error)
    reader.readAsDataURL(blob)
  })

  async function send(source, port) {
    let next
    port.onmessage = () => next?.()
    try {
      let blob = source
      if (typeof source === 'string') {
        const response = await fetch(source)
        if (!response.ok) throw new Error(String(response.status))
        blob = await response.blob()
      }
      for (let at = 0; at < blob.size; at += PIECE) {
        const piece = await encode(blob.slice(at, at + PIECE))
        const written = new Promise((resolve) => { next = resolve })
        port.postMessage('+' + piece)
        await written
      }
      port.postMessage('done')
    } catch {
      port.postMessage('failed')
    }
  }

  const saver = {
    /** Holds what `url` names while the person picks where to save it. Null when it's already gone. */
    claim(id, url) {
      const link = clicked?.url === url ? clicked : null
      const blob = blobs.get(url) ?? link?.blob
      if (!blob && url.startsWith('blob:')) return null
      held.set(id, blob ?? url)
      return { name: link?.name ?? '', type: blob?.type ?? '' }
    },
    /** Waits for the port that carries `id`. */
    begin(id) {
      const source = held.get(id)
      held.delete(id)
      if (!source) return false
      window.addEventListener('message', function take(event) {
        if (event.data !== 'usual-save:' + id || !event.ports[0]) return
        event.stopImmediatePropagation()
        window.removeEventListener('message', take, true)
        void send(source, event.ports[0])
      }, true)
      return true
    },
    drop(id) { held.delete(id) }
  }
  Object.defineProperty(window, 'usualSaver', { value: Object.freeze(saver) })
})()
