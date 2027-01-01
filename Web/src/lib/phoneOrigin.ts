const label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
const tailnetShape = new RegExp(`^https://(?:${label}\\.)+ts\\.net$`)
/** At least two labels, the last starting with a letter, so an IP address isn't one. */
const publicShape = new RegExp(`^https://(?:${label}\\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])$`)
/** Names that mean this computer or this network, and Tailscale's own. */
const notPublic = /\.(?:localhost|local|internal)$|[/.]ts\.net$/

const matches = (value: unknown, shape: RegExp): value is string => typeof value === 'string' && value.length <= 261 && shape.test(value)

/** `value` when it's exactly `https://<name>.ts.net`, in lowercase, else `null`. All a page or a server may name by itself. */
export function tailnetOrigin(value: unknown): string | null {
  return matches(value, tailnetShape) ? value : null
}

/**
 * The public address the owner built in, like `https://iolite.example.org`; `null` in a private
 * build. Only the build may name one, so it takes no value: one from a server or the page's own
 * address would send a sign-in to whoever named it.
 */
export function publicOrigin(): string | null {
  const native = typeof window !== 'undefined' && window.location?.origin === 'http://localhost:9186'
    ? (window as Window & { iolitePublicOrigin?: string }).iolitePublicOrigin : undefined
  const value: unknown = import.meta.env.VITE_USUALBOT_PHONE_ORIGIN || native
  return matches(value, publicShape) && !notPublic.test(value) ? value : null
}

/**
 * The build's address for this same server, on the owner's tailnet or public; `null` unless it's a
 * bare https origin in lowercase. A mistyped one mustn't send session IDs to another site.
 */
export function phoneOrigin(): string | null {
  return tailnetOrigin(import.meta.env.VITE_USUALBOT_PHONE_ORIGIN) ?? publicOrigin()
}

/**
 * Where a phone opens this web app: the build's address, or this page's own when it's a tailnet one.
 * Only ever the bare origin, so the open chat's path never leaves the page. `null` when neither is
 * trusted, as on localhost with no address built in.
 */
export function phoneWebApp(page: Pick<Location, 'origin'> = window.location): string | null {
  return phoneOrigin() ?? tailnetOrigin(page.origin)
}
