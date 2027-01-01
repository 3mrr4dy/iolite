/** Connect Phone in the demo: a code nobody can use, made here. Nothing is asked of a server. */
import type { PairingAPI } from '@/model/pairing/pairingAPI'

export const demoPairingAPI: PairingAPI = {
  issue: async () => ({ code: 'demo'.padEnd(43, '0'), expires_in: 120, origin: 'https://demo.example.ts.net' }),
  status: async () => ({ status: 'pending' }),
  cancel: async () => undefined
}
