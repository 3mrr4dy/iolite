import { describe, expect, it } from 'vitest'
import { headerFit } from '@/features/sidebar/macHeader'

describe('Mac window controls and sidebar share the same top row', () => {
  it.each([2, 3, 4])('keeps all %i actions reachable as the sidebar and zoom change', (actions) => {
    for (const zoom of [0.8, 0.9, 1, 1.1, 1.25, 1.5]) {
      for (let width = 220; width <= 380; width += 2) {
        const available = width - 1 - 78 / zoom - 4
        const fit = headerFit(available, actions)
        const shown = actions - fit.folded
        const required = fit.button * (shown + 2) + 8 + (shown - 1) * 2
        expect(fit.button).toBeGreaterThanOrEqual(24)
        expect(required).toBeLessThanOrEqual(available + 0.001)
        if (width >= 250 && zoom >= 1) expect(fit.folded).toBe(0)
        // One pixel of width never moves a size by more than a pixel.
        const next = headerFit(available + 1, actions)
        expect(Math.abs(next.button - fit.button)).toBeLessThanOrEqual(1)
        if (fit.label) expect(required - fit.button + 120).toBeLessThanOrEqual(available)
      }
    }
  })

  it('uses the full New session label only when it fits beside the other controls', () => {
    for (const width of [104, 118, 143]) {
      expect(headerFit(100 + width - 0.1, 2, width).label).toBe(false)
      expect(headerFit(100 + width, 2, width).label).toBe(true)
    }
  })
})
