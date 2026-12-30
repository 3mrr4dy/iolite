/**
 * Keeps each profile's files on the start page through a reload (`startFileStore.ts`), by following its
 * message box: what's added is kept, and what's removed or sent is deleted. What can't be brought back
 * is named, so a message never goes without a file you thought was there.
 */
import { composerState } from '@/features/composer/composerState'
import type { Attachment } from '@/model/chat/attachment'
import { isVoiceNote } from '@/model/chat/voiceNote'
import { startDraftKey } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'
import { Observable } from '@/model/observable'
import { startFileStore, type StartFileStore, type StoredFile } from './startFileStore'

export class StartFileKeeper extends Observable {
  /** A browser whose storage doesn't answer mustn't hold Send for longer. */
  static readonly readMs = 3000

  /** The files from before the reload are still being read: Send waits for them. */
  isReading = false
  /** They couldn't be read, so nobody knows whether the waiting words had any. */
  readFailed = false
  /** Where files came back, when that's not on the shared profile: the page goes there once. */
  resume: string | null = null

  private started = false
  private closed = false
  private readonly boxes = new Map<string, { files: Map<string, Attachment>; stop: () => void }>()
  private readonly missing = new Map<string, StoredFile[]>()
  private readonly unkept = new Set<Attachment>()

  constructor(
    private readonly gatewayId: string,
    /** `null` keeps nothing: the demo. */
    private readonly store: StartFileStore | null
  ) {
    super()
    this.isReading = store !== null
  }

  private box(profile: string) {
    return composerState(this.gatewayId, startDraftKey(profile))
  }

  /** Brings back every profile's files, once. `hadWords`: a draft was waiting, so files may have been with it. */
  async start(hadWords = false) {
    if (this.started || !this.store) return
    this.started = true
    let timer: ReturnType<typeof setTimeout> | undefined
    const late = new Promise<null>((resolve) => { timer = setTimeout(() => resolve(null), StartFileKeeper.readMs) })
    const stored = await Promise.race([this.store.read(this.gatewayId), late])
    clearTimeout(timer)
    if (this.closed) return
    this.isReading = false
    this.readFailed = stored === null && hadWords
    for (const profile of new Set(stored?.map((item) => item.profile))) {
      const own = stored!.filter((item) => item.profile === profile)
      const files = own.flatMap((item) => item.file ?? [])
      const missing = own.filter((item) => !item.file)
      if (missing.length) this.missing.set(profile, missing)
      this.follow(profile)
      for (const file of files) this.boxes.get(profile)!.files.set(file.id, file)
      this.box(profile).addAttachments(files)
    }
    const profiles = [...new Set(stored?.map((item) => item.profile))]
    this.resume = profiles.includes('default') ? null : (profiles[0] ?? null)
    this.changed()
  }

  /** Keeps `profile`'s box from now on, shown or not. */
  follow(profile: string) {
    if (!this.store || this.closed || this.boxes.has(profile)) return
    const box = this.box(profile)
    this.boxes.set(profile, { files: new Map(), stop: box.subscribe(() => this.sync(profile)) })
    this.sync(profile)
  }

  private sync(profile: string) {
    const kept = this.boxes.get(profile)!.files
    const now = this.box(profile).attachments
    const gone = [...kept.values()].filter((file) => !now.some((item) => item.id === file.id))
    for (const file of gone) {
      kept.delete(file.id)
      this.unkept.delete(file)
    }
    if (gone.length) void this.store!.remove({ gatewayId: this.gatewayId, profile }, gone.map((file) => file.id))
    for (const file of now) {
      const before = kept.get(file.id)
      if (before === file) continue
      if (before) this.unkept.delete(before)
      kept.set(file.id, file)
      // A recording's words aren't kept with it, and it mustn't go without them: only its name is.
      void this.store!.put({ gatewayId: this.gatewayId, profile }, file, isVoiceNote(file.name)).then((ok) => {
        if (ok || this.closed || kept.get(file.id) !== file) return
        this.unkept.add(file)
        this.changed()
      })
    }
    this.changed()
  }

  /** Names of files from before the reload that have to be added again. */
  lostNames(profile: string): string[] {
    return this.missing.get(profile)?.map((item) => item.name) ?? []
  }

  /** Names of files in the box that a reload would lose. */
  unkeptNames(profile: string): string[] {
    return this.box(profile).attachments.filter((file) => this.unkept.has(file)).map((file) => file.name)
  }

  /** You've read which files are gone, or the message went without them. */
  forgetLost(profile: string) {
    const missing = this.missing.get(profile)
    if (!missing && !this.readFailed) return
    this.readFailed = false
    this.missing.delete(profile)
    if (missing) void this.store?.remove({ gatewayId: this.gatewayId, profile }, missing.map((item) => item.id))
    this.changed()
  }

  close() {
    this.closed = true
    for (const { stop } of this.boxes.values()) stop()
    this.boxes.clear()
  }
}

const keepers = new Map<string, StartFileKeeper>()
GatewayStore.onWipe((gatewayId) => {
  keepers.get(gatewayId)?.close()
  keepers.delete(gatewayId)
  return startFileStore.wipe(gatewayId)
})

export function startFileKeeper(gateway: GatewayModel): StartFileKeeper {
  let keeper = keepers.get(gateway.id)
  if (!keeper) keepers.set(gateway.id, (keeper = new StartFileKeeper(gateway.id, gateway.isDemo ? null : startFileStore)))
  return keeper
}
