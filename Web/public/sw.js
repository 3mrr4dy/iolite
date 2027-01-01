/*
 * iolite's service worker: Web Push from the usual-bot plugin, and the installable app.
 *
 * The same file runs in two kinds of registration (src/model/notifications/platform.ts):
 * - `/`, the app: keeps the page and its files so the app starts without a network, and shows the
 *   page's own notifications.
 * - `/push/<gateway>/<device>/`, one per gateway: holds that gateway's push subscription (each
 *   gateway signs with its own key, and a registration holds one) and shows what it pushes.
 *
 * What a push carries is in Integrations/usual-bot/README.md › What a browser is sent. Plain
 * JavaScript, no build step: the page's bundle can't be imported here. tests/notifications runs it.
 */
'use strict'

const STATE_CACHE = 'usualbot-state'
const STATE_URL = '/__usualbot/state'
const APP_CACHE = 'usualbot-app-v1'
// Hashed files from older builds pile up; the oldest go past this many.
const APP_CACHE_LIMIT = 150
// The hashed files the page last said it uses (src/features/notifications/pwa.ts), which trimming leaves alone.
const PAGE_FILES_URL = '/__usualbot/files'
const APP_FILES = [
  '/manifest.webmanifest', '/favicon.svg', '/apple-touch-icon.png', '/badge-96.png',
  '/icon-192.png', '/icon-512.png', '/icon-maskable-512.png'
]
// What a build makes under /assets/, each with its contents' hash in its name.
const BUILD_FILE = /^\/assets\/[\w-][\w.-]*\.(?:js|css|json|woff2?|ttf|png|svg|webp)$/
// An answer picked on a notification while no tab was open, for the tab opened to give it.
const ANSWER_URL = '/__usualbot/answer'
// The chat a clicked notification asked for, until a page has opened it (src/model/notifications/opens.ts).
const OPEN_URL = '/__usualbot/open'
// A question's choices show as buttons only this many or fewer, each cut to this length
// (src/model/notifications/answers.ts, NotificationActions.swift).
const MAX_CHOICES = 4
const MAX_CHOICE_LENGTH = 40
// What another app shared to the installed app (the manifest's `share_target`), for the page to take
// (src/model/share/shared.ts).
const SHARE_CACHE = 'usualbot-share'
const SHARE_URL = '/__usualbot/shared'

/** `{gateway, device}` from a push registration's scope; empty for the app's own. */
function scopeParts(scope) {
  const match = /\/push\/([^/]+)\/([^/]+)\/$/.exec(new URL(scope).pathname)
  return match ? { gateway: decodeURIComponent(match[1]), device: decodeURIComponent(match[2]) } : {}
}

/** The page's address for a chat (src/features/shell/routes.ts): a room is `room:<id>`, a session `session:<id>`. */
function chatPath(gateway, chat) {
  if (!gateway) return '/'
  const base = '/g/' + encodeURIComponent(gateway)
  if (!chat) return base
  if (chat.startsWith('room:')) return base + '/r/' + encodeURIComponent(chat.slice(5))
  if (chat.startsWith('session:')) return base + '/sessions/' + encodeURIComponent(chat.slice(8))
  return base + '/c/' + encodeURIComponent(chat)
}

/** The gateway and chat a page's address shows, or null. */
function chatOf(url) {
  const parts = new URL(url).pathname.split('/').filter(Boolean).map(decodeURIComponent)
  if (parts[0] !== 'g' || !parts[1] || !parts[3]) return null
  if (parts[2] === 'c') return { gateway: parts[1], chat: parts[3] }
  if (parts[2] === 'r') return { gateway: parts[1], chat: 'room:' + parts[3] }
  if (parts[2] === 'sessions') return { gateway: parts[1], chat: 'session:' + parts[3] }
  return null
}

/** The gateway a page's address is on, or null (`/g/<gateway>/…`). */
function gatewayOf(url) {
  const parts = new URL(url).pathname.split('/').filter(Boolean)
  return parts[0] === 'g' && parts[1] ? decodeURIComponent(parts[1]) : null
}

/** How many buttons this browser's notifications show: Chromium 2, Safari and Firefox none. */
function maxActions() {
  return typeof Notification !== 'undefined' && Notification.maxActions > 0 ? Notification.maxActions : 0
}

/** A choice as its button shows it: one line, cut with "…" when long. */
function choiceTitle(choice) {
  const line = Array.from(String(choice).split(/\r\n|\r|\n/).join(' '))
  return line.length <= MAX_CHOICE_LENGTH ? line.join('') : line.slice(0, MAX_CHOICE_LENGTH - 1).join('') + '…'
}

/**
 * The buttons a notification asking `ask` shows (`actionsFor` in answers.ts is the page's copy):
 * Allow once and Don't allow, or a question's choices. A question shows all its choices or none,
 * so a button never hides that there were others. Browsers have no typed reply on a notification.
 */
function actionsFor(ask, max) {
  if (!ask || !max) return []
  if (ask.kind === 'approval') {
    const deny = { action: 'deny', title: 'Don’t allow' }
    return (ask.allows_once ? [{ action: 'allow', title: 'Allow once' }, deny] : [deny]).slice(0, max)
  }
  const choices = ask.kind === 'question' && Array.isArray(ask.choices) ? ask.choices : []
  if (!choices.length || choices.length > Math.min(max, MAX_CHOICES)) return []
  return choices.map((choice, index) => ({ action: 'choice.' + index, title: choiceTitle(choice) }))
}

/** The answer an action on a notification carrying `data` gives, or null for one that only opens the chat (`NotificationResponse`). */
function responseFor(action, data) {
  if (!action || !data || !data.chat || !data.prompt || !data.ask) return null
  const ask = data.ask
  if (ask.kind === 'approval' && (action === 'allow' || action === 'deny')) return { kind: 'approve', prompt: data.prompt, choice: action === 'allow' ? 'once' : 'deny' }
  const match = /^choice\.(\d+)$/.exec(action)
  if (!match || ask.kind !== 'question') return null
  const index = Number(match[1])
  // The choice the button said, so a question that changed since doesn't take it.
  const shown = Array.isArray(ask.choices) && typeof ask.choices[index] === 'string' ? ask.choices[index] : null
  return { kind: 'pick', prompt: data.prompt, index, shown }
}

/** What `showNotification` gets for a push. With two gateways the body starts with which one, as the Mac's subtitle does. */
function notificationFor(payload, gateway, names, max = maxActions()) {
  const title = payload.title || 'iolite'
  const named = gateway && names && Object.keys(names).length > 1 ? names[gateway] : null
  const body = named ? named + ' · ' + (payload.body || '') : payload.body || ''
  const options = {
    body,
    icon: '/icon-192.png?v=io2',
    badge: '/badge-96.png?v=io2',
    silent: payload.sound === false,
    data: { gateway: gateway || null, chat: payload.chat || null, kind: payload.kind || null, prompt: payload.prompt || null, ask: (payload.prompt && payload.ask) || null }
  }
  // Only a request a Bot Chat shows carries `ask`: one asked in another app's chat is answered there.
  const actions = actionsFor(options.data.ask, max)
  if (actions.length) options.actions = actions
  // A chat's new notification replaces its last, and still alerts.
  if (payload.tag) {
    options.tag = payload.tag
    options.renotify = true
  }
  if (typeof payload.sent_at === 'number') options.timestamp = Math.round(payload.sent_at * 1000)
  return { title, options }
}

async function readState() {
  try {
    const response = await (await caches.open(STATE_CACHE)).match(STATE_URL)
    return response ? await response.json() : { badge: 0, names: {} }
  } catch {
    return { badge: 0, names: {} }
  }
}

/** The app icon counts each pushed reply while no page shows it, as the Mac's notification extension does. */
async function bumpBadge(state) {
  const badge = (state.badge || 0) + 1
  if (self.navigator && self.navigator.setAppBadge) await self.navigator.setAppBadge(badge).catch(() => undefined)
  const cache = await caches.open(STATE_CACHE)
  await cache.put(STATE_URL, new Response(JSON.stringify({ ...state, badge }), { headers: { 'content-type': 'application/json' } }))
}

async function pages() {
  return self.clients.matchAll({ type: 'window', includeUncontrolled: true })
}

async function onPush(event) {
  let payload
  try {
    payload = event.data ? event.data.json() : {}
  } catch {
    payload = { body: event.data ? event.data.text() : '' }
  }
  const gateway = payload.gateway || scopeParts(self.registration.scope).gateway || null
  const windows = await pages()
  // A page of ours in front, on that chat: you're reading it (the plugin may not have heard yet).
  const reading = payload.chat
    ? windows.find((client) => {
        const shown = client.focused && chatOf(client.url)
        return shown && shown.chat === payload.chat && (!gateway || shown.gateway === gateway)
      })
    : null
  const state = await readState()
  const { title, options } = notificationFor(payload, gateway, state.names)
  if (reading) {
    reading.postMessage({ type: 'usualbot:push', gateway, chat: payload.chat })
    // Safari ends a subscription after three pushes that show nothing: this one shows, silent, and goes at once.
    const tag = options.tag || 'usualbot-reading'
    await self.registration.showNotification(title, { ...options, tag, renotify: false, silent: true })
    for (const shown of await self.registration.getNotifications({ tag })) shown.close()
    return
  }
  await self.registration.showNotification(title, options)
  if (payload.kind === 'message' && !payload.interim && !windows.some((client) => client.visibilityState === 'visible')) await bumpBadge(state)
  // Open pages look again at which gateways have news (the switcher's dot), and Settings hears its test arrived.
  for (const client of windows) client.postMessage({ type: 'usualbot:pushed', gateway, kind: payload.kind || null })
}

/**
 * Opens the chat a notification is about: in a tab already open (the page navigates), or a new one.
 * Kept too, as a message is lost on a page still loading, and iOS can open the installed app at its
 * start address or bring back one it suspended. The page takes it once.
 */
async function openChat(data) {
  const gateway = (data && data.gateway) || null
  const chat = (data && data.chat) || null
  const at = Date.now()
  const windows = await pages()
  try {
    await (await caches.open(STATE_CACHE)).put(OPEN_URL, new Response(JSON.stringify({ gateway, chat, at }), { headers: { 'content-type': 'application/json' } }))
  } catch {
    // No room to keep it: the message or the address still says it.
  }
  const tab = windows.find((client) => client.focused) || windows.find((client) => client.visibilityState === 'visible') || windows[0]
  if (tab) {
    // Not `navigate`: a push registration doesn't control the page, and the page keeps its state.
    const focused = await Promise.resolve(tab.focus()).then(
      () => true,
      () => false
    )
    // A page that can't come forward would open the chat out of sight.
    const opened = !focused && (await self.clients.openWindow(chatPath(gateway, chat)).then(
      () => true,
      () => false
    ))
    if (!opened) tab.postMessage({ type: 'usualbot:open', gateway, chat, at })
    return
  }
  await self.clients.openWindow(chatPath(gateway, chat))
}

/**
 * Hands what you picked on a notification to a tab, which answers in the chat: one on that
 * gateway if there is one, as it needn't switch. With none open, one opens on the chat and finds
 * the answer kept for it. The tab says how it went only when it didn't.
 */
async function handAnswer(data, response) {
  const gateway = data.gateway || null
  const windows = await pages()
  const tab =
    windows.find((client) => gateway && gatewayOf(client.url) === gateway) ||
    windows.find((client) => client.focused) ||
    windows.find((client) => client.visibilityState === 'visible') ||
    windows[0]
  if (tab) {
    tab.postMessage({ type: 'usualbot:answer', gateway, chat: data.chat, response })
    return
  }
  const cache = await caches.open(STATE_CACHE)
  const kept = { gateway, chat: data.chat, response, at: Date.now() }
  await cache.put(ANSWER_URL, new Response(JSON.stringify(kept), { headers: { 'content-type': 'application/json' } }))
  await self.clients.openWindow(chatPath(gateway, data.chat))
}

function onNotificationClick(event) {
  event.notification.close()
  const data = event.notification.data
  const response = responseFor(event.action, data)
  return response ? handAnswer(data, response) : openChat(data)
}

function keyBytes(key) {
  const base64 = key.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(key.length / 4) * 4, '=')
  return Uint8Array.from(atob(base64), (character) => character.charCodeAt(0))
}

/** The browser renewed this gateway's subscription: tell the gateway, as the page does on every load. */
async function resubscribe(event) {
  const { gateway, device } = scopeParts(self.registration.scope)
  if (!gateway || !device) return
  const base = '/api/gateways/' + encodeURIComponent(gateway) + '/http/api/plugins/usual-bot'
  let subscription = event.newSubscription
  if (!subscription) {
    let key = event.oldSubscription && event.oldSubscription.options && event.oldSubscription.options.applicationServerKey
    if (!key) {
      const answer = await fetch(base + '/web-push')
      if (!answer.ok) return
      key = keyBytes((await answer.json()).key)
    }
    subscription = await self.registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key })
  }
  const json = subscription.toJSON()
  await fetch(base + '/devices/' + encodeURIComponent(device), {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ subscription: { endpoint: json.endpoint, keys: json.keys } })
  })
}

// MARK: - The installable app: start without a network

/**
 * Whether an answer is the file `key` names, rather than a sign-in page, a redirect or part of it.
 * A build file is the same for everyone, so a proxy's `private` or `no-store` doesn't matter for it.
 */
function keepable(key, response) {
  if (response.status !== 200 || response.redirected || response.type !== 'basic') return false
  const html = /^text\/html\b/i.test(response.headers.get('content-type') || '')
  if (BUILD_FILE.test(key)) return !html
  return html === (key === '/') && !/\b(?:no-store|private)\b/i.test(response.headers.get('cache-control') || '')
}

/** Saves an answer. The page already has its own copy, so a full disk or a download cut short only means nothing is kept. */
async function save(key, response) {
  try {
    // A sign-in page can answer at any address. Only the app's page has its root.
    if (key === '/' && !/\bid="root"/.test(await response.clone().text())) return
    const cache = await caches.open(APP_CACHE)
    await cache.put(key, response)
    if (BUILD_FILE.test(key)) await trim(cache)
  } catch {
    // The next load tries again.
  }
}

/** The copy kept for `key`, or undefined when there's none or the browser's storage can't be read. */
async function keptFile(key) {
  try {
    const response = await (await caches.open(APP_CACHE)).match(key, { ignoreVary: true })
    return response && keepable(key, response) ? response : undefined
  } catch {
    return undefined
  }
}

async function trim(cache) {
  const keys = await cache.keys()
  if (keys.length <= APP_CACHE_LIMIT) return
  // The open build's own files can be the oldest here: a file an update didn't change keeps its name.
  const list = await (await caches.open(STATE_CACHE)).match(PAGE_FILES_URL)
  const needed = new Set(['/', ...APP_FILES, ...(list ? await list.json() : [])])
  const spare = keys.filter((key) => !needed.has(new URL(typeof key === 'string' ? key : key.url, self.location.origin).pathname))
  for (const old of spare.slice(0, keys.length - APP_CACHE_LIMIT)) await cache.delete(old)
}

/**
 * Keeps the build files a page is using. On a first visit they load before this worker answers for
 * the page, so it never saw them. They come from the browser's own cache only: downloading them again
 * would compete with the page. One that isn't there is kept the next time the page asks for it.
 */
async function keepFiles(files) {
  if (scopeParts(self.registration.scope).gateway || !Array.isArray(files)) return
  // Only stable build assets. Bound the protected set so languages and
  // themes opened later can never disable eviction.
  const paths = [...new Set(files.filter((file) => typeof file === 'string' && BUILD_FILE.test(file)))].slice(0, 64)
  if (!paths.length) return
  await (await caches.open(STATE_CACHE)).put(PAGE_FILES_URL, new Response(JSON.stringify(paths)))
  const keep = async (key, options) => {
    try {
      if (await keptFile(key)) return
      const response = await fetch(key, options)
      if (keepable(key, response)) await save(key, response)
    } catch {
      // Offline, or not in the browser's cache. The others are still worth keeping.
    }
  }
  // The worker didn't see the navigation which installed it.
  await keep('/', { cache: 'force-cache', redirect: 'error' })
  await Promise.all(paths.map((path) => keep(path, { cache: 'only-if-cached', mode: 'same-origin', redirect: 'error' })))
}

/** The page, and files whose name doesn't change: the network's when it answers, else the last one kept. */
async function networkFirst(request, key, later) {
  try {
    const response = await fetch(request)
    if (keepable(key, response)) later(save(key, response.clone()))
    return response
  } catch (error) {
    const kept = await keptFile(key)
    if (kept) return kept
    throw error
  }
}

/** Hashed build files never change: kept ones are used as they are. */
async function cacheFirst(request, key, later) {
  const kept = await keptFile(key)
  if (kept) return kept
  const response = await fetch(request)
  if (keepable(key, response)) later(save(key, response.clone()))
  return response
}

/** Gives the page its answer as soon as it starts arriving; the worker stays up until the copy is saved. */
function answer(event, strategy, key) {
  let saving
  const response = strategy(event.request, key, (work) => {
    saving = work
  })
  event.respondWith(response)
  event.waitUntil(response.then(() => saving, () => undefined))
}

/**
 * Keeps what was shared, the files as they came, and opens the page to pick a chat for it. Nothing
 * is sent from here. Something that can't be read leaves nothing, and the page says so.
 */
async function takeShare(request) {
  try {
    const form = await request.formData()
    const cache = await caches.open(SHARE_CACHE)
    for (const key of await cache.keys()) await cache.delete(key)
    const field = (name) => {
      const value = form.get(name)
      return typeof value === 'string' ? value : ''
    }
    const files = form.getAll('files').filter((file) => file && typeof file === 'object' && typeof file.size === 'number')
    for (const [index, file] of files.entries()) {
      await cache.put(SHARE_URL + '/' + index, new Response(file, { headers: { 'content-type': file.type || 'application/octet-stream' } }))
    }
    const kept = { title: field('title'), text: field('text'), url: field('url'), files: files.map((file) => ({ name: file.name || '', type: file.type || '' })), at: Date.now() }
    await cache.put(SHARE_URL, new Response(JSON.stringify(kept), { headers: { 'content-type': 'application/json' } }))
  } catch {
    // The page finds nothing, and says so.
  }
  return Response.redirect(new URL('/?share=1', self.location.origin).href, 303)
}

function onFetch(event) {
  const request = event.request
  if (scopeParts(self.registration.scope).gateway) return
  const url = new URL(request.url)
  if (request.method === 'POST' && url.origin === self.location.origin && url.pathname === '/share') return event.respondWith(takeShare(request))
  if (request.method !== 'GET') return
  // The API and its sockets always go to the server; the offline copy of chats is the page's own (IndexedDB).
  if (url.origin !== self.location.origin || url.pathname.startsWith('/api/') || url.pathname === '/login' || url.pathname.startsWith('/auth/')) return
  // Every address is the same page (the app routes itself), kept as `/`.
  if (request.mode === 'navigate') answer(event, networkFirst, '/')
  else if (BUILD_FILE.test(url.pathname)) answer(event, cacheFirst, url.pathname)
  else if (APP_FILES.includes(url.pathname)) answer(event, networkFirst, url.pathname)
}

if (typeof self.addEventListener === 'function') {
  self.addEventListener('install', () => self.skipWaiting())
  self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()))
  self.addEventListener('push', (event) => event.waitUntil(onPush(event)))
  self.addEventListener('notificationclick', (event) => event.waitUntil(onNotificationClick(event)))
  self.addEventListener('pushsubscriptionchange', (event) => event.waitUntil(resubscribe(event)))
  self.addEventListener('fetch', onFetch)
  self.addEventListener('message', (event) => {
    if (event.data && event.data.type === 'keep-files') event.waitUntil(keepFiles(event.data.files))
  })
}

// For tests (tests/notifications/sw.test.ts), which run this file with a stand-in `self`.
self.usualBotWorker = { scopeParts, chatPath, chatOf, gatewayOf, notificationFor, actionsFor, choiceTitle, responseFor, onPush, openChat, handAnswer, onNotificationClick, resubscribe, takeShare, onFetch, keepFiles }
