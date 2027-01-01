// @vitest-environment jsdom
/** The chosen theme on the page and on the browser's own bar (src/theme/appearance.ts, index.html). */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { expect, it, vi } from 'vitest'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: true, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})

// Not `new URL(…, import.meta.url)` in one: for a page's tests Vite turns that into an address it serves.
const here = import.meta.url
const read = (path: string) => readFileSync(fileURLToPath(new URL(`../../${path}`, here)), 'utf8')

it('starts in the device’s theme, then follows your choice for both of its themes', async () => {
  const page = read('index.html')
  const styles = read('src/styles.css')
  const windows = [.../\n:root \{[^}]*--window: (#\w+)/.exec(styles)!.slice(1), .../\n\.dark \{[^}]*--window: (#\w+)/.exec(styles)!.slice(1)]
  document.head.innerHTML = page.slice(page.indexOf('<head>') + 6, page.indexOf('</head>')).replace(/<link[^>]*>/g, '')
  const bars = () => [...document.querySelectorAll('meta[name="theme-color"]')].map((meta) => meta.getAttribute('content'))
  expect(bars()).toEqual(windows)
  // Before any script, a dark device gets the dark window rather than a white page.
  expect(styles).toMatch(new RegExp(`prefers-color-scheme: dark\\) \\{\\s*:root:not\\(\\[data-appearance\\]\\) \\{[^}]*--window: ${windows[1]}`))

  const style = document.head.appendChild(document.createElement('style'))
  style.textContent = `:root { --window: ${windows[0]} } :root.dark { --window: ${windows[1]} }`
  const { apply, setAppearance } = await import('@/theme/appearance')
  apply()
  expect(document.documentElement.dataset.appearance).toBe('dark')
  setAppearance('light')
  expect(document.documentElement.dataset.appearance).toBe('light')
  expect(document.documentElement.classList.contains('dark')).toBe(false)
  expect(bars()).toEqual([windows[0], windows[0]])
})
