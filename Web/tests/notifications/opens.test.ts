/** A clicked notification's chat opens once: from its message, or kept for a page that missed it. */
import { describe, expect, it, vi } from 'vitest'
import type { AppInfo } from '@shared/api'
import { createDemoApp } from '@/demo'
import { NotificationCenter, type WorkerMessage } from '@/model/notifications/center'
import { memoryStore, NotificationChoices } from '@/model/notifications/choices'
import { parsePendingOpen, pendingOpenMs } from '@/model/notifications/opens'
import type { PushPlatform } from '@/model/notifications/platform'

const info: AppInfo = { build: { version: '1.0', build: 0, commit: 'test' }, demo: true, gateways: [], allowedGateways: [] }
const click = { gateway: 'demo-work', chat: 'forge', at: Date.now() }
const opened = { gatewayId: 'demo-work', chat: 'forge' }
const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

function setUp() {
  const box = { kept: click as unknown }
  const worker = new EventTarget()
  vi.stubGlobal('window', new EventTarget())
  vi.stubGlobal('document', Object.assign(new EventTarget(), { visibilityState: 'visible', hasFocus: () => true, querySelector: () => null }))
  vi.stubGlobal('navigator', { serviceWorker: worker })
  const platform: PushPlatform = {
    support: () => 'ready',
    permission: () => 'granted',
    requestPermission: async () => 'granted',
    subscribe: async () => ({ endpoint: 'https://push.example.com/x', keys: {} }),
    unsubscribe: async () => undefined,
    deviceName: () => 'Safari on iPhone'
  }
  const app = createDemoApp(info, new URLSearchParams())
  const center = new NotificationCenter(app, {
    choices: new NotificationChoices(memoryStore()),
    platform,
    presenceSender: () => ({ send: async () => undefined }),
    shelf: {
      show: async () => undefined,
      shown: async () => [],
      remember: async () => undefined,
      takeOpen: async () => {
        const taken = box.kept
        box.kept = null
        return taken
      }
    }
  })
  center.start()
  const say = (data: WorkerMessage) => worker.dispatchEvent(Object.assign(new Event('message'), { data }))
  return { center, box, say, stop: () => (center.stop(), vi.unstubAllGlobals()) }
}

describe('a clicked notification', () => {
  it('waits, kept, until something can open its chat', async () => {
    const { center, box, say, stop } = setUp()
    say({ type: 'usualbot:open', ...click })
    window.dispatchEvent(new Event('focus'))
    await settle()
    expect(box.kept).toEqual(click)
    const targets: unknown[] = []
    center.followOpens((target) => targets.push(target))
    await settle()
    expect(targets).toEqual([opened])
    expect(box.kept).toBeNull()
    stop()
  })

  it('opens once when it comes both ways, and again for another click', async () => {
    const { center, box, say, stop } = setUp()
    box.kept = null
    const targets: unknown[] = []
    center.followOpens((target) => targets.push(target))
    await settle()
    box.kept = click
    // iOS brings the page back, and the message comes after.
    window.dispatchEvent(new Event('focus'))
    await settle()
    say({ type: 'usualbot:open', ...click })
    await settle()
    expect(targets).toEqual([opened])
    say({ type: 'usualbot:open', ...click, at: click.at + 1 })
    expect(targets).toEqual([opened, opened])
    stop()
  })

  it('is dropped once it’s old or unreadable', () => {
    expect(parsePendingOpen(click, click.at + pendingOpenMs)).toEqual(click)
    expect(parsePendingOpen(click, click.at + pendingOpenMs + 1)).toBeNull()
    expect(parsePendingOpen({ gateway: 'gw', chat: 'forge' })).toBeNull()
  })
})
