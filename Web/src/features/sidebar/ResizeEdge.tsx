import type { KeyboardEvent as ReactKeyboardEvent } from 'react'
import { useColumnDrag } from '@/features/shell/useColumnDrag'
import { useEdgePreview } from '@/features/sidebar/SidebarColumn'
import { dragged, railWidth } from '@/features/sidebar/sidebarWidth'
import type { SidebarWidthControl } from '@/features/sidebar/useSidebarSize'

/** How far an arrow key moves the edge. */
const keyStep = 20

/** Either sidebar's edge: drag it, or move it with the arrow keys. Narrower than a list fits it's the rail; a double click goes between the two. */
export function ResizeEdge({ size, label, onToggle }: { size: SidebarWidthControl; label: string; onToggle: () => void }) {
  const { width, preview } = useEdgePreview(size)
  const drag = useColumnDrag(width, preview, size.settle, dragged, 'start')
  // Right to left, the sidebar is on the right and its edge goes left to widen it.
  const outward = (element: Element) => (getComputedStyle(element).direction === 'rtl' ? -1 : 1)
  const step = (event: ReactKeyboardEvent) => {
    if ((event.key === 'Home' || event.key === 'End') && !event.altKey && !event.metaKey && !event.ctrlKey) {
      event.preventDefault()
      size.settle(event.key === 'Home' ? railWidth : size.most)
      return
    }
    const by = event.key === 'ArrowRight' ? 1 : event.key === 'ArrowLeft' ? -1 : 0
    if (!by || event.altKey || event.metaKey || event.ctrlKey) return
    event.preventDefault()
    const wider = by * outward(event.currentTarget) > 0
    // One step crosses the gap between the rail and the narrowest list.
    size.settle(size.isRail ? (wider ? dragged(size.width, 100) : railWidth) : wider ? dragged(size.width, keyStep) : size.width - keyStep)
  }
  return (
    <div
      role="separator"
      aria-orientation="vertical"
      aria-label={label}
      aria-valuemin={railWidth}
      aria-valuemax={size.most}
      aria-valuenow={Math.round(width)}
      tabIndex={0}
      className="absolute top-0 -end-1 bottom-0 z-10 w-2 cursor-col-resize touch-none outline-none after:absolute after:inset-y-0 after:end-[3px] after:w-[2px] after:bg-ink/25 after:opacity-0 after:transition-opacity after:duration-150 hover:after:opacity-100 hover:after:delay-150 focus-visible:after:bg-ring focus-visible:after:opacity-100 select-none data-dragging:after:opacity-100 data-dragging:after:delay-0"
      onKeyDown={step}
      onDoubleClick={onToggle}
      {...drag}
    />
  )
}
