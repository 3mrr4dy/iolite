/**
 * Per-browser preferences in localStorage. Every read and write survives a browser that refuses
 * storage (private windows, blocked site data): the app then just forgets between visits.
 */
const PREFIX = 'usualbot.'
let sealed = false

export const local = {
  get(key: string): string | null {
    try {
      return window.localStorage.getItem(PREFIX + key)
    } catch {
      return null
    }
  },
  set(key: string, value: string | null) {
    try {
      if (value === null) window.localStorage.removeItem(PREFIX + key)
      else if (!sealed) window.localStorage.setItem(PREFIX + key, value)
    } catch {
      // Storage refused: keep going without it.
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
    try {
      const storage = window.localStorage
      const keys = Array.from({ length: storage.length }, (_, index) => storage.key(index))
      for (const key of keys) if (key?.startsWith(PREFIX) && !kept.includes(key.slice(PREFIX.length))) storage.removeItem(key)
    } catch {
      // Storage refused: nothing was kept.
    }
  },
  /** Writes nothing more for as long as this page lives: it signed out, and a timer still running can't bring anything back. */
  seal() {
    sealed = true
  }
}
