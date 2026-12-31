/**
 * The list of a turn's tools that floats beside the conversation (WorkPanel.tsx). One turn shows at a
 * time, the running one or a finished one, and only what you press opens or closes it. Without room
 * beside the conversation there's none, and the same list opens in place under its line instead.
 */
import { createContext, useContext, useLayoutEffect, useState, type RefObject } from 'react'

export interface WorkPanelControl {
  /** The turn shown, by any of its names (`OpenedRunsContext`). */
  shown: string | null
  show: (name: string | null) => void
}

export const WorkPanelContext = createContext<WorkPanelControl | null>(null)
export const workPanelId = 'work-panel'

/** For the line of the turn with these names; `null` where its list opens in place. */
export function useWorkPanel(names: readonly string[]): { open: boolean; toggle: () => void } | null {
  const panel = useContext(WorkPanelContext)
  if (!panel || names.length === 0) return null
  const open = panel.shown !== null && names.includes(panel.shown)
  return { open, toggle: () => panel.show(open ? null : names[0]) }
}

/** The least a conversation needs to have the panel beside it. */
const roomyWidth = 740

export function useRoomForPanel(inside: RefObject<HTMLElement | null>): boolean {
  const [roomy, setRoomy] = useState(false)
  useLayoutEffect(() => {
    const frame = inside.current?.closest<HTMLElement>('.chat-frame')
    if (!frame) return
    const measure = () => setRoomy(frame.clientWidth >= roomyWidth)
    measure()
    const watch = new ResizeObserver(measure)
    watch.observe(frame)
    return () => watch.disconnect()
  }, [inside])
  return roomy
}
