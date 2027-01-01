/**
 * The list of a turn's tools that floats beside the conversation (WorkPanel.tsx). One turn shows at a
 * time, the running one or a finished one, and only what you press opens or closes it. Without room
 * beside the conversation there's none, and the same list opens in place under its line instead.
 */
import { createContext, useContext, useLayoutEffect, useState, type RefObject } from 'react'

export interface WorkPanelControl {
  /** Transcript row IDs are local to the chat. Tool call IDs can recur across turns. */
  shown: number | null
  live: number | null
  show: (row: number | null) => void
}

export const WorkPanelContext = createContext<WorkPanelControl | null>(null)
export const workPanelId = 'work-panel'

/** Use the first activity row during a turn and after it has finished. */
export function useWorkPanel(target: number | 'live' | null): { open: boolean; toggle: () => void } | null {
  const panel = useContext(WorkPanelContext)
  if (!panel) return null
  const row = target === 'live' ? panel.live : target
  if (row === null) return null
  const open = panel.shown === row
  return { open, toggle: () => panel.show(open ? null : row) }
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
