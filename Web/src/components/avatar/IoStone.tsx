import { useEffect, useRef } from 'react'
import { prefersStillness } from '@/lib/motion'
import './ioStone.css'

export type IoState = 'ready' | 'thinking' | 'working' | 'needs-approval' | 'done' | 'disconnected' | 'failed' | 'stopping' | 'stopped'

/** Io-Stone.svg and the six supplied expression vectors share this exact outline. */
const outline = 'M9.1 36Q10.3 27 18.6 22.6L43 10.2Q50.6 6.4 58 10.3L82 22.1Q90 26.2 91.2 35.6L94 55.4C96.5 74.2 82 84.5 62.5 84.5L44 84.5Q36 84.5 30.5 88.4L24 92.4Q18.5 95.3 18.5 89.6L18.5 78.1C10.3 73.9 5 66.5 6.1 55.1Z'

/** The stone's tilt. The other expressions keep the resting one. */
const tilts: Partial<Record<IoState, number>> = { working: -5, 'needs-approval': 4, done: -12 }
const tiltOf = (state: IoState) => tilts[state] ?? -10

/** `io-look`, `io-eye` and `io-cursor` are what the waiting line moves (features/thread/activity.css); elsewhere they rest. */
function Expression({ state }: { state: IoState }) {
  if (state === 'working') {
    return (
      <g fill="none" stroke="currentColor" strokeWidth={6} strokeLinecap="round" strokeLinejoin="round">
        <path d="M39 42L51 50 39 58" />
        <path className="io-cursor" d="M60 58H74" />
      </g>
    )
  }
  if (state === 'done') return <path className="io-check" pathLength={1} d="M40 49L51 59 72 40" fill="none" stroke="currentColor" strokeWidth={8.5} strokeLinecap="round" strokeLinejoin="round" />
  if (state === 'needs-approval') {
    return (
      <>
        <rect x="43" y="38" width="11" height="24" rx="5.5" />
        <rect x="66" y="45" width="11" height="17" rx="5.5" />
        <path d="M65 35L77 31" stroke="currentColor" strokeLinecap="round" strokeWidth={5} />
      </>
    )
  }
  return (
    <g transform={state === 'thinking' ? 'translate(-4 -3)' : undefined}>
      <g className="io-look">
        <rect className="io-eye" x="40" y="38" width="11.4" height="24" rx="6" />
        <rect className="io-eye" x="63" y="38" width="11.4" height="24" rx="6" />
      </g>
    </g>
  )
}

/** One short move into each expression, from the tilt it had. Only a decision and a confirmed reply go past their mark. */
export function ioArrival(from: IoState, to: IoState): { frames: Keyframe[]; duration: number } {
  const start = `rotate(${tiltOf(from) - tiltOf(to)}deg)`
  const rest = 'rotate(0deg) scale(1)'
  if (to === 'needs-approval') return { frames: [{ transform: `${start} scale(1)` }, { transform: 'rotate(5deg) scale(1.05)', offset: 0.55 }, { transform: rest }], duration: 300 }
  if (to === 'done') return { frames: [{ transform: `${start} scale(.92)` }, { transform: 'rotate(-2deg) scale(1.06)', offset: 0.6 }, { transform: rest }], duration: 300 }
  return { frames: [{ transform: `${start} scale(.95)` }, { transform: rest }], duration: 200 }
}

const canBeSeen = (node: Element) => {
  if (document.hidden || document.documentElement.hasAttribute('data-mac-occluded')) return false
  const rect = node.getBoundingClientRect()
  return rect.width > 0 && rect.bottom > 0 && rect.right > 0 && rect.top < window.innerHeight && rect.left < window.innerWidth
}

/** Decorative alongside the name or a textual status. No idle loops, decode requests or frame timers. */
export function IoStone({ state = 'ready', cutOut = false, className = '' }: { state?: IoState; cutOut?: boolean; className?: string }) {
  const svg = useRef<SVGSVGElement>(null)
  const previous = useRef(state)
  useEffect(() => {
    const from = previous.current
    previous.current = state
    const node = svg.current
    if (!node?.animate || from === state || prefersStillness() || !canBeSeen(node)) return
    const { frames, duration } = ioArrival(from, state)
    const easing = 'cubic-bezier(.2,.75,.25,1)'
    const moves = [node.animate(frames, { duration, easing })]
    const check = state === 'done' ? node.querySelector('.io-check') : null
    if (check) moves.push(check.animate([{ strokeDasharray: '1 1', strokeDashoffset: 1 }, { strokeDasharray: '1 1', strokeDashoffset: 0 }], { duration: 260, easing }))
    return () => moves.forEach((move) => move?.cancel())
  }, [state])
  return (
    <svg ref={svg} aria-hidden="true" focusable="false" viewBox="0 0 100 100" data-form="main" data-io-state={state}
      data-working={state === 'working' || state === 'thinking' || undefined} className={`io-stone ${className}`}>
      <g transform={`rotate(${tiltOf(state)} 50 50)`}>
        {cutOut && <path d={outline} fill="var(--window)" stroke="var(--window)" strokeWidth={11} strokeLinejoin="round" />}
        <path d={outline} className="io-body" />
        <g transform="rotate(-3 50 50)" fill="currentColor"><Expression state={state} /></g>
      </g>
    </svg>
  )
}
