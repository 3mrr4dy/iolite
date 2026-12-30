/**
 * The page inside the desktop app (Desktop/MacAlerts.swift): its notifications and Dock badge go
 * through the app, as a WKWebView has no Web Push or notifications of its own. The app answers only
 * to its own page, and only shows, lists and takes down what this says; your choices are applied
 * here, before anything is sent.
 *
 * In a browser there is no such app, and every part of this is left out.
 */
import type { Permission, PushPlatform } from '@/model/notifications/platform'
import type { NotificationShelf, ShownNotification } from '@/model/notifications/shelf'

interface MacHandler {
  postMessage(message: Record<string, unknown>): Promise<unknown>
}

/** The app dispatches this on `window` when a notification is clicked, with `{ gateway, chat }`. */
export const macOpenEvent = 'usualbot:mac-open'

function handler(): MacHandler | null {
  if (typeof window === 'undefined') return null
  const kit = (window as unknown as { webkit?: { messageHandlers?: { macAlerts?: MacHandler } } }).webkit
  return kit?.messageHandlers?.macAlerts ?? null
}

/** This page is in the desktop app. */
export function inMacApp(): boolean {
  return handler() !== null
}

/** `null` when the app didn't take it: an alert that can't show never breaks the page. */
async function ask(message: Record<string, unknown>): Promise<unknown> {
  try {
    return (await handler()?.postMessage(message)) ?? null
  } catch {
    return null
  }
}

function parsePermission(value: unknown): Permission {
  return value === 'granted' || value === 'denied' || value === 'default' ? value : 'unsupported'
}

/** The app's last answer; `permission()` can't wait for one. */
let permission: Permission = 'unsupported'

export const macPlatform: PushPlatform = {
  // No Web Push: alerts come only while the app is open.
  support: () => 'unsupported',
  alertsWithoutPush: true,
  permission: () => permission,

  async refreshPermission() {
    permission = parsePermission(await ask({ type: 'permission' }))
  },

  async requestPermission() {
    permission = parsePermission(await ask({ type: 'request' }))
    return permission
  },

  async subscribe() {
    throw new Error('The desktop app doesn’t take Web Push.')
  },

  /** Nothing is subscribed, but what the gateway's chats said goes, as a dropped registration's would. */
  async unsubscribe(gatewayId) {
    for (const notification of await macShelf.shown()) if (notification.data?.gateway === gatewayId) notification.close()
  },

  deviceName: () => 'Usual Bot on Mac'
}

export const macShelf: NotificationShelf = {
  async show(title, { body, tag, silent, data }) {
    // No `ask`: the app's notifications have no buttons, so a request is answered in its chat.
    await ask({ type: 'show', id: tag, title, body, silent, gateway: data.gateway ?? null, chat: data.chat ?? null, kind: data.kind ?? null, alertId: data.alertId ?? null })
  },

  async shown() {
    const list = await ask({ type: 'shown' })
    if (!Array.isArray(list)) return []
    return (list as Array<Record<string, unknown>>).flatMap((item): ShownNotification[] => {
      const { id } = item
      if (typeof id !== 'string') return []
      const text = (key: string) => (typeof item[key] === 'string' ? (item[key] as string) : undefined)
      return [
        {
          tag: id,
          data: { gateway: text('gateway'), chat: text('chat'), kind: text('kind'), alertId: text('alertId') },
          close: () => void ask({ type: 'close', ids: [id] })
        }
      ]
    })
  },

  // No service worker speaks for a closed app, so there's nothing to tell one.
  remember: async () => undefined
}

export function setMacBadge(count: number) {
  void ask({ type: 'badge', count })
}

/** Hears a notification's click, and tells the app the page can take one (a click can be what launched it). */
export function onMacOpen(open: (target: { gatewayId: string; chat: string }) => void): () => void {
  if (!inMacApp()) return () => undefined
  const listen = (event: Event) => {
    const detail = (event as CustomEvent<{ gateway?: unknown; chat?: unknown } | null>).detail
    if (typeof detail?.gateway === 'string' && typeof detail.chat === 'string') open({ gatewayId: detail.gateway, chat: detail.chat })
  }
  window.addEventListener(macOpenEvent, listen)
  // After the shell, which starts the center as it mounts, listens too.
  const ready = setTimeout(() => void ask({ type: 'ready' }), 0)
  return () => {
    clearTimeout(ready)
    window.removeEventListener(macOpenEvent, listen)
  }
}
