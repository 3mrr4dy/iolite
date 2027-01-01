/** index.html's own links, which load before any of the app's code can fix them. */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { expect, it } from 'vitest'

const page = readFileSync(fileURLToPath(new URL('../../index.html', import.meta.url)), 'utf8')

it('asks for the manifest with the sign-in cookie, at the page’s own origin', () => {
  const links = page.match(/<link[^>]*rel="manifest"[^>]*>/g)
  expect(links).toHaveLength(1)
  expect(links![0]).toContain('crossorigin="use-credentials"')
  expect(links![0]).toMatch(/href="\/manifest\.webmanifest[?"]/)
})

it('has the root sw.js knows the app’s page by', () => {
  expect(page).toContain('id="root"')
})
