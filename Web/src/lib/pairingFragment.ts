/**
 * A phone's own Camera opens a pairing code as a page. Only the iolite app uses the code, so here it's
 * dropped before anything can keep the address, and the page opens as usual.
 */
export function dropPairingFragment(page: Window = window) {
  if (!page.location.hash.startsWith('#iolite-pair=')) return
  page.history.replaceState(page.history.state, '', page.location.pathname + page.location.search)
}
