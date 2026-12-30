import { type ComponentType, createElement, type ReactNode, useEffect, useSyncExternalStore } from 'react'

interface Loading<P> {
  view: ComponentType<P> | null
  failed: boolean
}

/** What to show while a deferred view isn't here: `failed` once its files couldn't be read. */
export interface DeferredWait {
  failed: boolean
  retry: () => void
}

/** Said when a part of the page's own files couldn't be read. An update can remove the files an open page was built with. */
export const deferredProblem = 'This part of Usual Bot didn’t load. Check your connection and try again. If Usual Bot was just updated, reload the page.'

/**
 * A view whose code loads when it first shows, or at `preload()`. Unlike `React.lazy`, one that's
 * already loaded draws at once, with no pass through its placeholder, and a failed load can be
 * tried again.
 */
export function deferredView<P extends object>(load: () => Promise<ComponentType<P>>, placeholder: (wait: DeferredWait, props: P) => ReactNode): ComponentType<P> & { preload: () => void } {
  let state: Loading<P> = { view: null, failed: false }
  let isLoading = false
  const listeners = new Set<() => void>()
  const set = (next: Loading<P>) => {
    state = next
    for (const listener of [...listeners]) listener()
  }
  const subscribe = (listener: () => void) => {
    listeners.add(listener)
    return () => void listeners.delete(listener)
  }
  const read = () => state
  const preload = () => {
    if (isLoading || state.view) return
    isLoading = true
    if (state.failed) set({ view: null, failed: false })
    load().then(
      (view) => {
        isLoading = false
        set({ view, failed: false })
      },
      (error: unknown) => {
        isLoading = false
        console.warn('[usual-bot] A part of the page didn’t load', error)
        set({ view: null, failed: true })
      }
    )
  }
  function Deferred(props: P) {
    const { view, failed } = useSyncExternalStore(subscribe, read)
    // Showing it again after a preload that failed offline tries once more.
    useEffect(preload, [])
    return view ? createElement(view, props) : placeholder({ failed, retry: preload }, props)
  }
  return Object.assign(Deferred, { preload })
}

/** Runs `work` once the page has nothing more pressing to do; returns how to call it off. Safari has no idle callback. */
export function whenIdle(work: () => void): () => void {
  if (typeof window.requestIdleCallback === 'function') {
    const id = window.requestIdleCallback(work, { timeout: 5_000 })
    return () => window.cancelIdleCallback(id)
  }
  const id = window.setTimeout(work, 1_500)
  return () => window.clearTimeout(id)
}
