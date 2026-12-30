/**
 * The build's address for this same server on the owner's tailnet; `null` unless it's exactly
 * `https://<name>.ts.net`, in lowercase. A mistyped one mustn't send session IDs to another site.
 */
export function phoneOrigin(value: unknown = import.meta.env.VITE_USUALBOT_PHONE_ORIGIN): string | null {
  const label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
  return typeof value === 'string' && value.length <= 261 && new RegExp(`^https://(?:${label}\\.)+ts\\.net$`).test(value) ? value : null
}

/**
 * Where a phone opens this web app: the build's address, or this page's own when it's a tailnet one.
 * Only ever the bare origin, so the open chat's path never leaves the page. `null` when neither is
 * trusted, as on localhost with no address built in.
 */
export function phoneWebApp(page: Pick<Location, 'origin'> = window.location): string | null {
  return phoneOrigin() ?? phoneOrigin(page.origin)
}
