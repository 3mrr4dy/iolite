/**
 * One open Connect Phone dialog: asks for a code when it opens, watches whether it was used, and
 * takes it back when it closes. The code lives only in this object, and only while it can be used.
 */
import { phoneOrigin, tailnetOrigin } from '@/lib/phoneOrigin'
import { Observable } from '@/model/observable'
import { type PairingAPI, PairingFailure, type PairingKind, type PairingProblem } from '@/model/pairing/pairingAPI'

export type PairingState =
  | { kind: 'starting' }
  /** `link` holds the code: draw it, and nothing else. */
  | { kind: 'ready'; link: string; secondsLeft: number }
  /** For a computer: the code to read and type there, never in a link, and the address to open. */
  | { kind: 'ready'; typed: string; origin: string; secondsLeft: number }
  | { kind: 'paired' }
  | { kind: 'expired' }
  /** The dialog is fading out. */
  | { kind: 'closed' }
  | { kind: 'problem'; problem: PairingProblem }

const codeShapes: Record<PairingKind, RegExp> = { phone: /^[A-Za-z0-9_-]{43}$/, browser: /^[A-Z0-9]{12}$/ }
/** How long a switch waits for the other code's cancel. A stuck one mustn't block the dialog. */
const cancelPatience = 3000
/** Codes last two minutes. A server that says far more isn't following the contract. */
const longestLife = 600
const pollEvery = 2000
const pollAfterFailure = 5000
const pollAfterBusy = 15_000

const fields = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null ? (value as Record<string, unknown>) : {})

/** What the phones read: the trusted origin, and the code in the fragment, which browsers never send. */
export const pairingLink = (origin: string, code: string) => `${origin}/#iolite-pair=${code}`

export class PhonePairing extends Observable {
  state: PairingState = { kind: 'starting' }
  private code: string | null = null
  private codeFor: PairingKind = 'phone'
  /** The last cancel sent. */
  private cancelled: Promise<unknown> = Promise.resolve()
  private deadline = 0
  /** Moves on every open, refresh and close, so an answer to an earlier one is known for late. */
  private run = 0
  private visible = true
  private ticks: ReturnType<typeof setInterval> | undefined
  private nextPoll: ReturnType<typeof setTimeout> | undefined
  private polling: AbortController | null = null

  /** `configured`: the build's own phone address, which the server's must match. */
  constructor(
    private readonly api: PairingAPI,
    private readonly configured: string | null = phoneOrigin()
  ) {
    super()
  }

  /** Asks for a code, giving up the one shown. Only opening the dialog or pressing its button does this. */
  start(codeFor: PairingKind = this.codeFor) {
    const run = this.drop()
    const switched = codeFor !== this.codeFor
    this.codeFor = codeFor
    this.show({ kind: 'starting' })
    // React opens, closes and opens again in development. Waiting a moment makes that one code, not two.
    const ask = () => {
      if (run === this.run) void this.issue(run)
    }
    // Changing between the two kinds takes the other one back first, so both are never live at once.
    if (switched) void Promise.race([this.cancelled, new Promise((resolve) => setTimeout(resolve, cancelPatience))]).then(ask)
    else queueMicrotask(ask)
  }

  /** The dialog closed. A result stays as it is while the dialog fades. */
  close() {
    this.drop()
    if (this.state.kind === 'ready' || this.state.kind === 'starting') this.show({ kind: 'closed' })
  }

  /** The page is going away. The browser may bring it back as it was, without the code. */
  leave() {
    this.drop()
    if (this.state.kind === 'ready' || this.state.kind === 'starting') this.show({ kind: 'expired' })
  }

  /** A page in the background doesn't ask. Back in front, it asks at once. */
  setVisible(visible: boolean) {
    if (visible === this.visible) return
    this.visible = visible
    if (!visible) return this.stopPolling()
    this.tick()
    if (this.code) void this.poll(this.run)
  }

  private show(state: PairingState) {
    this.state = state
    this.changed()
  }

  private stopPolling() {
    clearTimeout(this.nextPoll)
    this.polling?.abort()
    this.polling = null
  }

  /** Forgets the code without telling the server. */
  private forget() {
    clearInterval(this.ticks)
    this.stopPolling()
    this.code = null
  }

  /** Forgets the code and has the server do so too. */
  private drop(): number {
    const code = this.code
    this.forget()
    if (code) this.takeBack(code)
    return ++this.run
  }

  private takeBack(code: string) {
    // Best effort: the server drops it by itself within two minutes.
    this.cancelled = this.api.cancel(code).catch(() => undefined)
  }

  private async issue(run: number) {
    const asked = Date.now()
    const { codeFor } = this
    let answer: Record<string, unknown>
    try {
      answer = fields(await this.api.issue(codeFor))
    } catch (error) {
      if (run === this.run) this.show({ kind: 'problem', problem: error instanceof PairingFailure ? error.problem : 'server' })
      return
    }
    const given = (kind: PairingKind) => (typeof answer.code === 'string' && codeShapes[kind].test(answer.code) ? answer.code : null)
    const code = given(codeFor)
    const ignored = codeFor === 'browser' ? given('phone') : null
    if (run !== this.run) {
      const late = code ?? ignored
      if (late) this.takeBack(late)
      return
    }
    if (ignored) {
      // A server that doesn't know the kind made a phone's code instead.
      this.takeBack(ignored)
      return this.show({ kind: 'problem', problem: 'older' })
    }
    // A public address counts only when the build names that very one.
    const origin = this.configured === null ? tailnetOrigin(answer.origin) : answer.origin === this.configured ? this.configured : null
    const life = answer.expires_in
    const lasts = typeof life === 'number' && life > 0 && life <= longestLife
    if (!code || !lasts || !origin) {
      if (code) this.takeBack(code)
      return this.show({ kind: 'problem', problem: code && lasts ? 'address' : 'server' })
    }
    this.code = code
    // From when it was asked for, so the code never looks good for longer than it is.
    this.deadline = asked + life * 1000
    const secondsLeft = this.secondsLeft()
    this.show(codeFor === 'browser' ? { kind: 'ready', typed: code, origin, secondsLeft } : { kind: 'ready', link: pairingLink(origin, code), secondsLeft })
    this.ticks = setInterval(() => this.tick(), 1000)
    this.pollIn(pollEvery, run)
  }

  private secondsLeft() {
    return Math.max(0, Math.ceil((this.deadline - Date.now()) / 1000))
  }

  private tick() {
    if (this.state.kind !== 'ready') return
    const secondsLeft = this.secondsLeft()
    if (secondsLeft === 0) this.expire()
    else if (secondsLeft !== this.state.secondsLeft) this.show({ ...this.state, secondsLeft })
  }

  /** Time's up. Someone may have used the code in the last moment, so the server is asked once more. */
  private expire() {
    const { code, run } = this
    this.forget()
    this.show({ kind: 'expired' })
    if (!code || !this.visible) return
    this.polling = new AbortController()
    this.api.status(code, this.polling.signal).then(
      (answer) => {
        if (run === this.run && fields(answer).status === 'paired') this.show({ kind: 'paired' })
      },
      () => undefined
    )
  }

  private pollIn(wait: number, run: number) {
    clearTimeout(this.nextPoll)
    if (this.visible) this.nextPoll = setTimeout(() => void this.poll(run), wait)
  }

  private async poll(run: number) {
    if (run !== this.run || !this.code || !this.visible) return
    this.stopPolling()
    const asking = (this.polling = new AbortController())
    const current = () => run === this.run && this.code !== null && !asking.signal.aborted
    let status: unknown
    try {
      status = fields(await this.api.status(this.code, asking.signal)).status
    } catch (error) {
      if (!current()) return
      const problem = error instanceof PairingFailure ? error.problem : 'server'
      if (problem === 'signIn') {
        this.drop()
        return this.show({ kind: 'problem', problem })
      }
      // The code itself may still be fine, so it stays until its time is up.
      return this.pollIn(problem === 'busy' ? pollAfterBusy : pollAfterFailure, run)
    }
    if (!current()) return
    if (status === 'paired' || status === 'expired') {
      this.forget()
      return this.show({ kind: status })
    }
    this.pollIn(pollEvery, run)
  }
}
