import type { AppModel } from '@/model/AppModel'

/** Only the signed Mac bundle installs these handlers. The website has no native dependency. */
type Action = 'ready' | 'signin' | 'retry' | 'dark' | 'light' | 'expired' | 'drag'
type DesktopWindow = Window & {
  webkit?: { messageHandlers?: { usualDesktop?: { postMessage: (action: Action) => void } } }
  usualDemo?: boolean
  usualOpening?: Promise<Response | null>
  usualConnectionState?: () => 'gateway-signin-required' | 'connecting' | 'online'
}

const host = typeof window === 'undefined' ? undefined : (window as DesktopWindow).webkit?.messageHandlers?.usualDesktop
export const desktop = host !== undefined && window === window.top
export const desktopDemo = desktop && (window as DesktopWindow).usualDemo === true
/** Only the first bootstrap read can consume the fresh response started by the Mac shell. */
export function takeOpeningResponse() {
  if (!desktop || desktopDemo) return
  const page = window as DesktopWindow
  const pending = page.usualOpening
  delete page.usualOpening
  return pending
}

export const desktopAction = (action: Action) => host?.postMessage(action)

// The chat header itself is click-through between its buttons. A press in
// that gap may land on the transcript underneath it.
function headerPress(event: PointerEvent) {
  if (!event.isTrusted || event.button !== 0 || event.clientY > 60 || event.defaultPrevented) return
  if (!document.documentElement.hasAttribute('data-mac-window')) return
  const target = event.target
  if (!(target instanceof Element) || target.closest('button, a, input, textarea, select, label, summary, [role="button"], [role="separator"], [role="tab"], [role="menu"], [role="dialog"], [contenteditable]')) return
  if (target.closest('header, [data-mac-sidebar-header], .sidebar-shell[data-mode="rail"], [aria-label="Session tabs"]') ||
      (event.clientY < 54 && target.closest('.chat-under-header, .session-pane')) || event.clientY < 10) {
    desktopAction('drag')
  }
}

export function installDesktop() {
  document.addEventListener('pointerdown', headerPress)
  const sync = () => desktopAction(document.documentElement.classList.contains('dark') ? 'dark' : 'light')
  const visibility = () => document.documentElement.toggleAttribute('data-mac-occluded', document.hidden)
  visibility()
  document.addEventListener('visibilitychange', visibility)
  sync()
  new MutationObserver(sync).observe(document.documentElement, { attributeFilter: ['class'] })
}

/** Status for a local connection check, without making the model or its data public. */
export function watchDesktopConnection(app: AppModel) {
  if (!desktop || app.isDemo) return
  const target = window as DesktopWindow
  target.usualConnectionState = () => {
    const gateway = app.active
    if (!gateway) return 'gateway-signin-required'
    return gateway.onlineLink && gateway.rosterReads > 0 && !gateway.rosterProblem ? 'online' : 'connecting'
  }
  return () => { delete target.usualConnectionState }
}
