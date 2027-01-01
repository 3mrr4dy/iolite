/**
 * The files waiting on the start page and in each chat's message box, kept in this browser alone so a reload doesn't lose them. In an
 * IndexedDB of its own, beside the offline copy (`OfflineCache.ts`) and as private: they never leave
 * for our server, go when the gateway signs out, and go by themselves after a week. A file is written
 * down by name before its bytes, so one that couldn't be kept can still be named after the reload.
 */
import { type IDBPDatabase, openDB } from 'idb'
import { local } from '@/lib/storage'
import type { Attachment } from '@/model/chat/attachment'

export interface FileOwner {
  gatewayId: string
  /** Or the chat whose box they're in (`chatFiles`). */
  profile: string
}

interface FileRecord extends FileOwner {
  id: string
  name: string
  type: string
  notes?: string[]
  /** A voice note's length. Its words aren't kept: they're asked for again. */
  seconds?: number
  at: number
  /** Its bytes' size, once they're in. `null`: only the name is. */
  size: number | null
}

export interface StoredFile {
  profile: string
  id: string
  name: string
  /** `null` when only its name could be kept. */
  file: Attachment | null
}

const keyOf = (owner: FileOwner, id: string) => JSON.stringify([owner.gatewayId, owner.profile, id])

export class StartFileStore {
  /** All that's kept in this browser, whatever the gateway or profile. */
  static readonly maxBytes = 100 * 1024 * 1024
  static readonly maxFiles = 40
  static readonly maxAgeMs = 7 * 24 * 60 * 60_000

  private database: Promise<IDBPDatabase | null> | null = null
  /** One at a time, in the order asked: a file taken off is never written after that. */
  private work: Promise<unknown> = Promise.resolve()

  constructor(private readonly name = 'usualbot-start-files') {}

  private open(): Promise<IDBPDatabase | null> {
    this.database ??= (async () => {
      if (typeof indexedDB === 'undefined') return null
      try {
        return await openDB(this.name, 1, {
          upgrade(database) {
            database.createObjectStore('files')
            database.createObjectStore('bytes')
          }
        })
      } catch {
        return null
      }
    })()
    return this.database
  }

  private queue<T>(refused: T, run: (database: IDBPDatabase) => Promise<T>): Promise<T> {
    const done = this.work.then(async () => {
      const database = await this.open()
      // Somebody else's by now, in another tab (`local.isStale`).
      if (!database || local.isStale()) return refused
      try {
        return await run(database)
      } catch (error) {
        // Full or refused. The kind only: a message can hold a file's name.
        console.warn('[usual-bot] Couldn’t keep files waiting to send:', error instanceof Error ? error.name : 'unknown')
        return refused
      }
    })
    this.work = done
    return done
  }

  /** Keeps `file`, or, when there's no room, that it was there. Resolves to whether a reload brings it back. */
  put(owner: FileOwner, file: Attachment): Promise<boolean> {
    const key = keyOf(owner, file.id)
    const record: FileRecord = { ...owner, id: file.id, name: file.name, type: file.data.type, at: Date.now(), size: null, ...(file.notes && { notes: file.notes }), ...(file.seconds !== undefined && { seconds: file.seconds }) }
    return this.queue(false, async (database) => {
      const named = database.transaction(['files', 'bytes'], 'readwrite')
      await Promise.all([named.objectStore('files').put(record, key), named.objectStore('bytes').delete(key), named.done])
      if (file.data.size > StartFileStore.maxBytes) return false
      const bytes = await file.data.arrayBuffer()
      if (local.isStale()) return false
      const whole = database.transaction(['files', 'bytes'], 'readwrite')
      const files = whole.objectStore('files')
      const kept = ((await files.getAll()) as FileRecord[]).filter((item) => item.size !== null)
      const total = kept.reduce((sum, item) => sum + item.size!, bytes.byteLength)
      // Signed out or taken off in another tab meanwhile, or no room.
      if (!(await files.getKey(key)) || kept.length >= StartFileStore.maxFiles || total > StartFileStore.maxBytes) {
        await whole.done
        return false
      }
      await Promise.all([files.put({ ...record, size: bytes.byteLength }, key), whole.objectStore('bytes').put(bytes, key), whole.done])
      return true
    })
  }

  remove(owner: FileOwner, ids: readonly string[]): Promise<void> {
    return this.queue(undefined, (database) => this.drop(database, ids.map((id) => keyOf(owner, id))))
  }

  /** What's kept for a gateway, oldest first, once anything past its week is gone. `null` when it can't be read. */
  read(gatewayId: string, now = Date.now()): Promise<StoredFile[] | null> {
    return this.queue<StoredFile[] | null>(null, async (database) => {
      const records = (await database.getAll('files')) as FileRecord[]
      const old = records.filter((item) => now - item.at > StartFileStore.maxAgeMs)
      if (old.length) await this.drop(database, old.map((item) => keyOf(item, item.id)))
      const mine = records.filter((item) => item.gatewayId === gatewayId && !old.includes(item)).sort((a, b) => a.at - b.at)
      return Promise.all(mine.map(async ({ profile, id, name, type, notes, seconds, size }): Promise<StoredFile> => {
        const bytes = size === null ? undefined : ((await database.get('bytes', keyOf({ gatewayId, profile }, id))) as ArrayBuffer | undefined)
        return { profile, id, name, file: bytes && bytes.byteLength === size ? { id, name, data: new Blob([bytes], { type }), ...(notes && { notes }), ...(seconds !== undefined && { seconds }) } : null }
      }))
    })
  }

  /**
   * Puts a gateway's files under the box `to` names for each, or leaves them where it gives `null`. In
   * one step, so a page closed meanwhile finds every file in one box or the other.
   */
  move(gatewayId: string, to: (profile: string, id: string) => string | null): Promise<void> {
    return this.queue(undefined, async (database) => {
      const change = database.transaction(['files', 'bytes'], 'readwrite')
      const files = change.objectStore('files')
      const bytes = change.objectStore('bytes')
      for (const item of (await files.getAll()) as FileRecord[]) {
        const profile = item.gatewayId === gatewayId ? to(item.profile, item.id) : null
        if (profile === null || profile === item.profile) continue
        const from = keyOf(item, item.id)
        const next = { ...item, profile }
        const kept = (await bytes.get(from)) as ArrayBuffer | undefined
        await files.put(next, keyOf(next, item.id))
        if (kept) await bytes.put(kept, keyOf(next, item.id))
        await files.delete(from)
        await bytes.delete(from)
      }
      await change.done
    })
  }

  /** Deletes all of a gateway's, as it signed out or was removed, or only one box's. */
  wipe(gatewayId: string, profile?: string): Promise<void> {
    return this.queue(undefined, async (database) => {
      const records = (await database.getAll('files')) as FileRecord[]
      const gone = records.filter((item) => item.gatewayId === gatewayId && (profile === undefined || item.profile === profile))
      await this.drop(database, gone.map((item) => keyOf(item, item.id)))
    })
  }

  private async drop(database: IDBPDatabase, keys: string[]) {
    const change = database.transaction(['files', 'bytes'], 'readwrite')
    await Promise.all([...keys.flatMap((key) => [change.objectStore('files').delete(key), change.objectStore('bytes').delete(key)]), change.done])
  }

  /** Waits for the work so far, for tests. */
  async settled() {
    await this.work
  }
}

export const startFileStore = new StartFileStore()
