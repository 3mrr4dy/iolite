/**
 * The sidebar's width on a wide page, from UsualUI/RootView.swift (`ContactsSplitView`'s
 * `sidebarWidth`, `measureRoom`, `toggleSidebar`): as wide as you left it, the rail when the window
 * leaves the chat (and an open side panel) too little room, and ⌃⌘S between the two. The shell holds
 * the only one, for Bots and Sessions alike.
 */
import { useCallback, useMemo, useState, useSyncExternalStore } from 'react'
import { expandedWidth, fits, isRail, mergeOldSessionsSize, minListWidth, mostWidth, shownWidth, storedListWidth, storedWidth, storeListWidth, storeWidth, toggledWidth } from '@/features/sidebar/sidebarWidth'

export interface SidebarWidthControl {
  /** The width the sidebar shows at. */
  width: number
  /** The widest it can be dragged to now. */
  most: number
  isRail: boolean
  /** The window leaves room for the full list beside the chat, so Expand Sidebar can do something. */
  canLeaveRail: boolean
  drag(width: number | null): void
  settle(width: number): void
  toggle(): void
}

export function useWindowWidth(): number {
  return useSyncExternalStore(
    (listener) => {
      window.addEventListener('resize', listener)
      return () => window.removeEventListener('resize', listener)
    },
    () => window.innerWidth,
    () => 0
  )
}

/** `sessionsShown`: Sessions is on screen, not Bots, as the app opens. */
export function useSidebarSize(panelWidth: number, sessionsShown: boolean): SidebarWidthControl {
  const windowWidth = useWindowWidth()
  const [stored, setStored] = useState(() => {
    mergeOldSessionsSize(sessionsShown)
    return storedWidth()
  })
  const [list, setList] = useState(storedListWidth)
  const [dragging, setDragging] = useState<number | null>(null)
  const most = mostWidth(windowWidth, panelWidth)
  const width = shownWidth(stored, dragging === null ? null : Math.min(dragging, most), windowWidth, panelWidth)
  const rail = isRail(width)
  // Expand does something only when the window has room for the list beside the chat.
  const expanded = expandedWidth(list, windowWidth, panelWidth)
  const canLeaveRail = fits(windowWidth, expanded, panelWidth)

  const settle = useCallback((wanted: number) => {
    if (most < minListWidth) return
    const next = Math.round(Math.min(wanted, most))
    storeWidth(next)
    setStored(next)
    if (next < minListWidth) return
    storeListWidth(next)
    setList(next)
  }, [most])
  const toggle = useCallback(() => {
    if (rail && !canLeaveRail) return
    const next = toggledWidth(rail, expanded)
    // Not `settle`: the list's own width stays what you dragged it to.
    storeListWidth(list)
    storeWidth(next)
    setStored(next)
  }, [rail, canLeaveRail, expanded, list])

  return useMemo(
    () => ({ width, most, isRail: rail, canLeaveRail: rail && canLeaveRail, drag: setDragging, settle, toggle }),
    [width, most, rail, canLeaveRail, settle, toggle]
  )
}
