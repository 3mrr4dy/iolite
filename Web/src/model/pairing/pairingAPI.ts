/**
 * The three calls that let a phone sign in by scanning, or a computer by typing a code, all to the page's own origin: the sign-in
 * being shared is the one to this iolite server, not a gateway's, so they don't go through
 * `gatewayFetch`. A code is as good as a password while it lasts. It's only ever in a request's
 * body, and no error here carries a request's or an answer's words.
 */

/** Who the code is for: a phone that scans it, or a browser on another computer where it's typed. */
export type PairingKind = 'phone' | 'browser'

/** Why there's no code. `older`: this server can't make that kind yet. */
export type PairingProblem = 'older' | 'signIn' | 'refused' | 'busy' | 'offline' | 'address' | 'server'

export class PairingFailure extends Error {
  constructor(readonly problem: PairingProblem) {
    super('Pairing failed: ' + problem)
  }
}

export interface PairingAPI {
  /** The server's answer as it came: `PhonePairing` decides whether to trust it. */
  issue(kind: PairingKind): Promise<unknown>
  status(code: string, signal: AbortSignal): Promise<unknown>
  cancel(code: string): Promise<void>
}

const path = '/api/iolite/pairings'
/** Long enough for a phone hotspot; after it the code would be half used up anyway. */
const patience = 15_000

function problemOf(status: number): PairingProblem {
  if (status === 404 || status === 405 || status === 501) return 'older'
  if (status === 401) return 'signIn'
  if (status === 403) return 'refused'
  if (status === 429) return 'busy'
  return 'server'
}

async function post(address: string, body: object, options: { signal?: AbortSignal; keepalive?: boolean } = {}): Promise<Response> {
  let response: Response
  try {
    response = await fetch(address, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
      credentials: 'same-origin',
      cache: 'no-store',
      redirect: 'error',
      ...options
    })
  } catch {
    throw new PairingFailure('offline')
  }
  if (!response.ok) throw new PairingFailure(problemOf(response.status))
  return response
}

/** The answer, or `server` for one that isn't JSON. The parser's own error would quote it. */
async function read(response: Response): Promise<unknown> {
  try {
    return await response.json()
  } catch {
    throw new PairingFailure('server')
  }
}

export const pairingAPI: PairingAPI = {
  issue: async (kind) => read(await post(path, kind === 'browser' ? { kind } : {}, { signal: AbortSignal.timeout(patience) })),
  status: async (code, signal) => read(await post(path + '/status', { code }, { signal })),
  // `keepalive`: closing the page is one way to close the dialog.
  cancel: async (code) => void (await post(path + '/cancel', { code }, { keepalive: true }))
}
