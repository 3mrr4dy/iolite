import { useEffect, useRef } from 'react'
import { prefersStillness } from '@/lib/motion'
import './ioStone.css'

export type IoState = 'ready' | 'thinking' | 'working' | 'needs-approval' | 'done' | 'disconnected' | 'failed' | 'stopped'

/** Io-Stone.svg and the six supplied expression vectors share this exact outline. */
const outline = 'M9.1 36Q10.3 27 18.6 22.6L43 10.2Q50.6 6.4 58 10.3L82 22.1Q90 26.2 91.2 35.6L94 55.4C96.5 74.2 82 84.5 62.5 84.5L44 84.5Q36 84.5 30.5 88.4L24 92.4Q18.5 95.3 18.5 89.6L18.5 78.1C10.3 73.9 5 66.5 6.1 55.1Z'

function Expression({ state }: { state: IoState }) {
  if (state === 'working') return <path d="M39 42L51 50 39 58M60 58H74" fill="none" stroke="currentColor" strokeWidth={6} strokeLinecap="round" strokeLinejoin="round" />
  if (state === 'done') return <path d="M40 49L51 59 72 40" fill="none" stroke="currentColor" strokeWidth={8.5} strokeLinecap="round" strokeLinejoin="round" />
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
      <rect x="40" y="38" width="11.4" height="24" rx="6" />
      <rect x="63" y="38" width="11.4" height="24" rx="6" />
    </g>
  )
}

/** Decorative alongside the name or a textual status. No idle loops, decode requests or frame timers. */
export function IoStone({ state = 'ready', cutOut = false, className = '' }: { state?: IoState; cutOut?: boolean; className?: string }) {
  const svg = useRef<SVGSVGElement>(null)
  const previous = useRef(state)
  useEffect(() => {
    const from = previous.current
    previous.current = state
    const node = svg.current
    if (!node?.animate || from === state || prefersStillness() || document.hidden || document.documentElement.hasAttribute('data-mac-occluded')) return
    const rect = node.getBoundingClientRect()
    if (!rect.width || rect.bottom <= 0 || rect.right <= 0 || rect.top >= window.innerHeight || rect.left >= window.innerWidth) return
    const animation = node.animate(
      [{ transform: 'scale(.94) rotate(4deg)' }, { transform: 'scale(1) rotate(0deg)' }],
      { duration: 180, easing: 'cubic-bezier(.2,.75,.25,1)' }
    )
    return () => animation?.cancel()
  }, [state])
  const angle = state === 'working' ? -5 : state === 'needs-approval' ? 4 : state === 'done' ? -12 : -10
  return (
    <svg ref={svg} aria-hidden="true" focusable="false" viewBox="0 0 100 100" data-form="main" data-io-state={state}
      data-working={state === 'working' || state === 'thinking' || undefined} className={`io-stone ${className}`}>
      <g transform={`rotate(${angle} 50 50)`}>
        {cutOut && <path d={outline} fill="var(--window)" stroke="var(--window)" strokeWidth={11} strokeLinejoin="round" />}
        <path d={outline} className="io-body" />
        <g transform="rotate(-3 50 50)" fill="currentColor"><Expression state={state} /></g>
      </g>
    </svg>
  )
}
