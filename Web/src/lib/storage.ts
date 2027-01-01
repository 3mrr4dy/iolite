/**
 * Per-browser preferences in localStorage. Every read and write survives a browser that refuses
 * storage (private windows, blocked site data): the app then just forgets between visits.
 */
const PREFIX = 'usualbot.'
let sealed = false
/** Whose things are kept here (`model/browserSession.ts`), exactly as this page found it; `null` while the page belongs to nobody in particular. */
let belongsTo: string | null = null
export const ownerKey = 'owner'

export const local = {
  get(key: string): string | null {
    try {
      return window.localStorage.getItem(PREFIX + key)
    } catch {
      return null
    }
  },
  set(key: string, value: string | null) {
    if (local.isStale()) return
    try {
      if (value === null) window.localStorage.removeItem(PREFIX + key)
      else if (!sealed) window.localStorage.setItem(PREFIX + key, value)
    } catch {
      // Storage refused: keep going without it.
    }
  },
  /** Whether the browser lets this page look at storage at all. Full storage still does. */
  isReadable(): boolean {
    try {
      window.localStorage.getItem(PREFIX)
      return true
    } catch {
      return false
    }
  },
  getJSON<T>(key: string, fallback: T): T {
    const raw = local.get(key)
    if (raw === null) return fallback
    try {
      return JSON.parse(raw) as T
    } catch {
      return fallback
    }
  },
  setJSON(key: string, value: unknown) {
    local.set(key, value === undefined ? null : JSON.stringify(value))
  },
  /** Removes everything but `kept`. */
  clear(kept: readonly string[]) {
    if (local.isStale()) return
    try {
      const storage = window.localStorage
      const keys = Array.from({ length: storage.length }, (_, index) => storage.key(index))
      for (const key of keys) if (key?.startsWith(PREFIX) && !kept.includes(key.slice(PREFIX.length))) storage.removeItem(key)
    } catch {
      // Storage refused: nothing was kept.
    }
  },
  /** From now on this page writes only while what's kept is still `owner`'s. */
  bind(owner: string | null) {
    belongsTo = owner
  },
  /**
   * What's kept here was deleted or became somebody else's since this page opened, in another tab.
   * Nothing this page still has may be written or deleted. Read from storage each time: a tab that
   * was asleep hears of it late.
   */
  isStale(): boolean {
    return belongsTo !== null && local.get(ownerKey) !== belongsTo
  },
  /** Writes nothing more for as long as this page lives: it signed out, and a timer still running can't bring anything back. */
  seal() {
    sealed = true
  }
}
