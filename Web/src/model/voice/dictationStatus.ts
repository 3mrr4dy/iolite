/** One passive readiness check per speech profile. Never request client-direct credentials or send probe audio. */
import type { GatewayHTTP } from '@/gateway/http'
import { Observable } from '@/model/observable'
import { UsualPlugin } from '@/model/plugin'
import { profileQuery } from '@/model/voice/transcription'

export class DictationStatus extends Observable {
  ready = false
  private next = 0
  private pending: Promise<void> | null = null

  constructor(private readonly http: GatewayHTTP, private readonly profile: string | null) {
    super()
  }

  refresh(): Promise<void> {
    if (this.pending) return this.pending
    if (Date.now() < this.next) return Promise.resolve()
    this.pending = this.read().finally(() => { this.pending = null })
    return this.pending
  }

  private async read() {
    let ready = false
    try {
      const reply = await this.http<{ ready?: boolean }>(`${UsualPlugin.path}/dictation-status${profileQuery(this.profile)}`)
      ready = reply?.ready === true
      this.next = Date.now() + 60_000
    } catch {
      // No plugin, old plugin or interrupted connection. Never infer dictation from a chat or call model.
      this.next = Date.now() + 15_000
    }
    if (this.ready === ready) return
    this.ready = ready
    this.changed()
  }
}

const byGateway = new WeakMap<GatewayHTTP, Map<string | null, DictationStatus>>()

export function dictationStatus(http: GatewayHTTP, profile: string | null) {
  let profiles = byGateway.get(http)
  if (!profiles) byGateway.set(http, profiles = new Map())
  let status = profiles.get(profile)
  if (!status) profiles.set(profile, status = new DictationStatus(http, profile))
  return status
}
