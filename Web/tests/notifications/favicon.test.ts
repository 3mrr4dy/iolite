// @vitest-environment jsdom
/** The tab icon's dot (src/model/notifications/favicon.ts). */
import { expect, it, vi } from 'vitest'
import { setFaviconDot } from '@/model/notifications/favicon'

it('draws the dot in colours that read on the lilac icon, whichever theme the page is in', async () => {
  const fills: unknown[] = []
  const context = { drawImage: vi.fn(), beginPath: vi.fn(), arc: vi.fn(), fill: () => fills.push(context.fillStyle), fillStyle: '' }
  HTMLCanvasElement.prototype.getContext = (() => context) as never
  HTMLCanvasElement.prototype.toDataURL = () => 'data:image/png;base64,dot'
  vi.stubGlobal('Image', class {
    onload?: () => void
    set src(_: string) {
      queueMicrotask(() => this.onload?.())
    }
  })
  // Dark mode's accent is the icon's own lilac.
  document.head.innerHTML = '<style>:root { --io-lilac: #baacff; --new-pill: #baacff; --io-porcelain: #fbfafd; --io-deep: #6046ac }</style><link rel="icon" href="/favicon.svg?v=io2">'
  const link = document.querySelector<HTMLLinkElement>('link[rel="icon"]')!

  setFaviconDot(true)
  await vi.waitFor(() => expect(link.getAttribute('href')).toContain('data:image/png'))
  expect(fills).toEqual(['#fbfafd', '#6046ac'])
  setFaviconDot(false)
  expect(link.getAttribute('href')).toMatch(/^\/favicon\.svg\?v=/)
})
