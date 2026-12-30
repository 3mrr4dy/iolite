import { prefersStillness } from '@/lib/motion'

/**
 * Whether a motion started now would be drawn. A hidden page's animations can stand still: they pile
 * up on what they move, and one whose end takes something down never gets there. Things just take
 * their place then.
 */
export function drawsMotion(): boolean {
  return !document.hidden && !prefersStillness()
}
