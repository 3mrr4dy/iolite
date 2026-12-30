import { expect, it } from 'vitest'
import { flightTo } from '@/features/pictures/pictureFlight'

it('matches the top crop of a tall screenshot without a jump to its middle', () => {
  const full = { width: 100, height: 600, left: 0, top: 0 } as DOMRect
  const tile = { width: 50, height: 100, left: 25, top: 100 } as DOMRect
  expect(flightTo(full, tile, true)).toEqual({
    transform: 'translate(0px, -50px) scale(0.5)',
    clipPath: 'inset(0px 0px 400px 0px round 24px)'
  })
  expect(flightTo(full, tile).transform).toBe('translate(0px, -150px) scale(0.5)')
})
