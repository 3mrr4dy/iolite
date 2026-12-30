import { createContext, useContext, useState, type CSSProperties, type ReactNode } from 'react'
import { isRail, minListWidth, railWidth } from './sidebarWidth'
import type { SidebarWidthControl } from './useSidebarSize'

const Preview = createContext<{ width: number; set: (next: number | null) => void } | null>(null)

/** The edge and its column follow the pointer. The conversation and the list
 * receive the same children until the mode changes or the user lets go. */
export function SidebarColumn({ width, children }: { width: number; children: ReactNode }) {
  const [preview, set] = useState<number | null>(null)
  const shown = preview ?? width
  return (
    <div className="h-full" style={{ width: shown, '--sidebar-column': shown + 'px' } as CSSProperties}>
      <Preview.Provider value={{ width: shown, set }}>{children}</Preview.Provider>
    </div>
  )
}

export function useEdgePreview(size: SidebarWidthControl) {
  const column = useContext(Preview)
  function preview(value: number | null) {
    if (!column) return size.drag(value)
    const width = value === null ? null : Math.min(value, size.most)
    column.set(width)
    // Only a transition between list and rail needs a different tree.
    size.drag(width === null ? null : isRail(width) ? railWidth : minListWidth)
  }
  return { width: column?.width ?? size.width, preview }
}
