/**
 * What opens in place under a line of work: under a Bot's waiting bubble, its finished reply, a session's
 * "Worked for…" and the quiet lines between messages. Only a press opens or closes it. Its height and
 * opacity move together (workFold.css), and what's inside is on the page only while it's open or closing.
 */
import { type ReactNode, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { prefersStillness } from '@/lib/motion'
import { cn } from '@/lib/utils'
import '@/features/thread/workFold.css'

/** A little more than closing takes (workFold.css), ms. */
const closeTime = 260

export function WorkFold({
  open,
  starts = false,
  onClosed,
  id,
  label,
  className,
  children
}: {
  open: boolean
  /** Its rows were on screen already: open at first, to close from there. */
  starts?: boolean
  onClosed?: () => void
  id?: string
  label?: string
  /** For what holds the rows. */
  className?: string
  children: ReactNode
}) {
  const [mounted, setMounted] = useState(open || starts)
  const [shown, setShown] = useState(open || starts)
  const body = useRef<HTMLDivElement>(null)
  const closed = useRef(onClosed)
  useEffect(() => {
    closed.current = onClosed
  })
  if (open && !mounted) setMounted(true)
  useLayoutEffect(() => {
    if (!mounted) return
    // Laid out as it is now, for it to move from. Pressed again on its way, it turns back from there.
    void body.current?.offsetHeight
    setShown(open)
    if (open) return
    const timer = setTimeout(() => {
      setMounted(false)
      requestAnimationFrame(() => closed.current?.())
    }, prefersStillness() ? 0 : closeTime)
    return () => clearTimeout(timer)
  }, [open, mounted])
  if (!mounted) return null
  return (
    <div ref={body} id={id} role={label ? 'group' : undefined} aria-label={label} data-shown={shown} inert={!open} className="work-fold w-full min-w-0">
      <div className="min-h-0 min-w-0 overflow-hidden">
        <div className={cn('work-fold-rows min-w-0', className)}>{children}</div>
      </div>
    </div>
  )
}

/** Around the Simple view's list (StoryList.tsx), under the line that opens it: the same while the Bot works and after. */
export const workCard = 'my-1.5 flex flex-col'
/** Every step of the Advanced view, on a hairline. */
export const workRows = 'ms-2 my-1.5 flex flex-col border-s border-ink/10 ps-3 pe-1'
