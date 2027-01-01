import { useCallback, useEffect, useState } from 'react'

export type MacKind = 'system' | 'read' | 'write' | 'command' | 'application' | 'window'
export type MacDecision = 'ask' | 'allow' | 'deny'
export type MacComputerUse = 'off' | 'foreground' | 'background'

export interface MacAccessState {
  paired: boolean
  connected: boolean
  checking: boolean
  enabled: boolean
  account: boolean
  accessibility?: boolean | null
  screenCapture?: boolean
  /** Only for the Mac account. */
  computerUse?: MacComputerUse | null
  folder: string | null
  remembered: boolean
  warning: string | null
  decision: MacDecision
  reviewChanges: boolean
  preview: boolean
  overrides: Partial<Record<MacKind, MacDecision>>
  commandCount: number
  apps: { key: string; decision: MacDecision }[]
  busy: boolean
  shortcut: string | null
}

// The signed app listens for real button and picker interactions in a separate
// WebKit world. The page may ask for a display snapshot but cannot set a grant.
export function useMacAccess() {
  const [state, setState] = useState<MacAccessState | null>(null)
  const [error, setError] = useState<string | null>(null)
  const refresh = useCallback(() => {
    setError(null)
    document.dispatchEvent(new Event('iolite:mac-query'))
  }, [])

  useEffect(() => {
    const timeout = window.setTimeout(() => setError('This Mac hasn’t responded. Try again.'), 10000)
    const update = (event: Event) => {
      clearTimeout(timeout)
      try {
        const data = JSON.parse((event as CustomEvent<string>).detail) as MacAccessState | null
        if (!data || !Array.isArray(data.apps)) throw new Error()
        setState(data)
        setError(null)
      } catch {
        setError('Couldn’t load the settings for this Mac.')
      }
    }
    const visible = () => { if (!document.hidden) refresh() }
    document.addEventListener('iolite:mac-state', update)
    document.addEventListener('visibilitychange', visible)
    window.addEventListener('focus', visible)
    const timer = window.setInterval(() => { if (location.pathname === '/settings/mac-access') visible() }, 15000)
    document.dispatchEvent(new Event('iolite:mac-query'))
    return () => {
      clearTimeout(timeout)
      clearInterval(timer)
      document.removeEventListener('iolite:mac-state', update)
      document.removeEventListener('visibilitychange', visible)
      window.removeEventListener('focus', visible)
    }
  }, [refresh])

  return { state, error, refresh }
}
