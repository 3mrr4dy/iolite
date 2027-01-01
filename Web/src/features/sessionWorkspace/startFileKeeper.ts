/**
 * Keeps the files waiting in a message box through a reload (`startFileStore.ts`): the start page's, one
 * box per profile, and each chat's (`chatFiles`). It follows the box: what's added is kept, and what's removed or sent is deleted. What can't be brought back
 * is named, so a message never goes without a file you thought was there.
 */
import { boxesWithFiles, composerState } from '@/features/composer/composerState'
import { moveVoiceNotes } from '@/features/composer/VoiceNoteParts'
import type { Attachment } from '@/model/chat/attachment'
import { renamedBox, startDraftKey } from '@/model/chat/boxKeys'
import { attachToGateways } from '@/model/gateway/attachments'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { GatewayStore } from '@/model/gateway/store'
import { Observable } from '@/model/observable'
import { startFileStore, type StartFileStore, type StoredFile } from './startFileStore'

const chatPrefix = 'chat:'
/** A chat's box where the start page's have their profile. No profile's name has a colon. */
export const chatFiles = (contactId: string) => chatPrefix + contactId
const boxKey = (profile: string) => (profile.startsWith(chatPrefix) ? profile.slice(chatPrefix.length) : startDraftKey(profile))
/** Where a renamed Bot's files go: its own chat's, its next session's and its sessions'. */
const renamed = (profile: string, from: string, to: string) => {
  if (!profile.startsWith(chatPrefix)) return profile === from ? to : null
  const key = renamedBox(profile.slice(chatPrefix.length), from, to)
  return key === null ? null : chatFiles(key)
}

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
  /** Bots renamed while the kept files were being read, which name the old box. */
  private renames: Array<[from: string, to: string]> = []

  constructor(
    private readonly gatewayId: string,
    /** `null` keeps nothing: the demo. */
    private readonly store: StartFileStore | null
  ) {
    super()
    this.isReading = store !== null
  }

  private box(profile: string) {
    return composerState(this.gatewayId, boxKey(profile))
  }

  /** Brings back every box's files, once. `hadWords`: a draft was waiting, so files may have been with it. */
  async start(hadWords = false) {
    if (this.started || !this.store) return
    this.started = true
    let timer: ReturnType<typeof setTimeout> | undefined
    const late = new Promise<null>((resolve) => { timer = setTimeout(() => resolve(null), StartFileKeeper.readMs) })
    const read = await Promise.race([this.store.read(this.gatewayId), late])
    clearTimeout(timer)
    if (this.closed) return
    const stored = read?.map((item) => ({ ...item, profile: this.renames.reduce((profile, [from, to]) => renamed(profile, from, to) ?? profile, item.profile) })) ?? null
    this.renames = []
    this.isReading = false
    this.readFailed = stored === null && hadWords
    for (const profile of new Set(stored?.map((item) => item.profile))) {
      const own = stored!.filter((item) => item.profile === profile)
      // One can be in the box already, moved there with its Bot's name.
      const there = this.box(profile).attachments
      const files = own.flatMap((item) => (item.file && !there.some((file) => file.id === item.id) ? item.file : []))
      const missing = own.filter((item) => !item.file)
      if (missing.length) this.missing.set(profile, missing)
      this.follow(profile)
      for (const file of files) this.boxes.get(profile)!.files.set(file.id, file)
      this.box(profile).addAttachments(files)
    }
    const profiles = [...new Set(stored?.map((item) => item.profile))].filter((profile) => !profile.startsWith(chatPrefix))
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
      void this.store!.put({ gatewayId: this.gatewayId, profile }, file).then((ok) => {
        // Its box can have another name by now.
        if (ok || this.closed || ![...this.boxes.values()].some((box) => box.files.get(file.id) === file)) return
        this.unkept.add(file)
        this.changed()
      })
    }
    this.changed()
  }

  /**
   * Takes files from one box to another, with what was heard in a voice note. What's kept moves in one
   * step: neither deleted and written again, nor kept twice.
   */
  carry(from: string, to: string, files: readonly Attachment[]) {
    const ids = new Set(files.map((file) => file.id))
    this.shift(from, to, files)
    void this.store?.move(this.gatewayId, (profile, id) => (profile === from && ids.has(id) ? to : null))
  }

  private shift(from: string, to: string, files: readonly Attachment[]) {
    this.follow(to)
    const source = this.boxes.get(from)?.files
    for (const file of files) {
      if (source?.get(file.id) !== file) continue
      source.delete(file.id)
      this.boxes.get(to)?.files.set(file.id, file)
    }
    moveVoiceNotes(this.gatewayId, boxKey(from), boxKey(to), files)
    this.box(to).addAttachments([...files])
    this.box(from).sent(files)
  }

  /** A Bot renamed on the gateway keeps the files waiting in its boxes, shown or not. */
  rename(from: string, to: string) {
    if (this.closed) return
    if (this.isReading) this.renames.push([from, to])
    const start = startDraftKey(from)
    for (const key of boxesWithFiles(this.gatewayId)) {
      const profile = key === start ? from : chatFiles(key)
      const next = renamed(profile, from, to)
      if (next) this.shift(profile, next, this.box(profile).attachments)
    }
    for (const [profile, items] of [...this.missing]) {
      const next = renamed(profile, from, to)
      if (!next) continue
      this.missing.delete(profile)
      this.missing.set(next, [...(this.missing.get(next) ?? []), ...items])
    }
    void this.store?.move(this.gatewayId, (profile) => renamed(profile, from, to))
    this.changed()
  }

  /** A Bot that's gone takes the files waiting in its chat along. */
  forget(contactId: string) {
    const profile = chatFiles(contactId)
    this.missing.delete(profile)
    this.box(profile).sent(this.box(profile).attachments)
    void this.store?.wipe(this.gatewayId, profile)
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

// From the start, so a Bot renamed or deleted while no message box shows is followed too.
attachToGateways((gateway) => {
  const offs = [
    gateway.events.on('agentMoved', ({ from, to }) => startFileKeeper(gateway).rename(from, to)),
    gateway.events.on('agentForgotten', (id) => startFileKeeper(gateway).forget(id))
  ]
  return () => offs.forEach((off) => off())
})

export function startFileKeeper(gateway: GatewayModel): StartFileKeeper {
  let keeper = keepers.get(gateway.id)
  if (!keeper) keepers.set(gateway.id, (keeper = new StartFileKeeper(gateway.id, gateway.isDemo ? null : startFileStore)))
  return keeper
}
