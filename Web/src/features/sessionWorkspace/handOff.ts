/**
 * Continue on another device: a session's address, or a code where this page's own address means
 * nothing elsewhere (the Mac app and a server on this computer both open at localhost) and the build
 * names no address for the phone (`VITE_USUALBOT_PHONE_ORIGIN`). Both hold
 * IDs only, never a title or a message, and open only where the gateway is already signed in.
 */
import { toast } from 'sonner'
import { chatLink, copyText } from '@/features/shell/chatLinks'
import { parseRoute } from '@/features/shell/routes'
import { sessionContact } from '@/model/chat/workspace'

const codePrefix = 'usual-session:'

/** Whether an address leads back to the device that opens it. */
export function isLoopback(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, '')
  return host === 'localhost' || host.endsWith('.localhost') || host.startsWith('127.') || host === '::1' || host === '0.0.0.0'
}

/**
 * The build's address for this same server on the owner's tailnet; `null` unless it's exactly
 * `https://<name>.ts.net`, in lowercase. A mistyped one mustn't send session IDs to another site.
 */
export function phoneOrigin(value: unknown = import.meta.env.VITE_USUALBOT_PHONE_ORIGIN): string | null {
  const label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
  return typeof value === 'string' && value.length <= 261 && new RegExp(`^https://(?:${label}\\.)+ts\\.net$`).test(value) ? value : null
}

/** The session named by a pasted code or session link; `null` for an ordinary search. */
export function pastedSession(text: string): string | null {
  const value = text.trim()
  try {
    if (value.startsWith(codePrefix)) return decodeURIComponent(value.slice(codePrefix.length)) || null
    if (!/^https?:\/\/\S+$/i.test(value)) return null
    const route = parseRoute(new URL(value).pathname)
    return route.kind === 'workspace' ? route.session : null
  } catch {
    return null
  }
}

/** Shares the session's link, or copies it or its code, and says what to do with it. `draftStays`: it has words that won't be on the other device. */
export async function continueElsewhere(gatewayId: string, id: string, draftStays: boolean, page: Pick<Location, 'origin' | 'hostname'> = window.location, phone = phoneOrigin()) {
  const origin = isLoopback(page.hostname) ? phone : page.origin
  const link = origin && chatLink(gatewayId, sessionContact(id), null, origin)
  const draft = draftStays ? 'Its unsent draft stays on this device.' : ''
  if (link && window.isSecureContext && typeof navigator.share === 'function') {
    try {
      await navigator.share({ url: link })
      if (draft) toast(draft)
      return
    } catch (error) {
      if (error instanceof DOMException && error.name === 'AbortError') return
      // Refused here: copy it instead.
    }
  }
  if (!(await copyText(link ?? codePrefix + encodeURIComponent(id)))) {
    toast.error(`Couldn’t copy the ${link ? 'link' : 'code'}. This browser didn’t allow it.`)
    return
  }
  const next = link ? 'Open it on your other device, or paste it in Search there.' : 'On your other device, open Sessions and paste it in Search.'
  toast(link ? 'Session link copied' : 'Session code copied', { description: [next, draft].filter(Boolean).join(' ') })
}
