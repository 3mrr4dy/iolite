/** Io's colours, outline and icon version are written down once per platform. These say they agree, and that words on them read. */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { mainBotColor } from '@/components/avatar/avatarStyle'
import { IoStone } from '@/components/avatar/IoStone'

const read = (path: string) => readFileSync(fileURLToPath(new URL(`../../../${path}`, import.meta.url)), 'utf8')
const styles = read('Web/src/styles.css')
const blockOf = (selector: string) => new RegExp(`\\n${selector.replace('.', '\\.')} \\{([^}]*)\\}`).exec(styles)![1]
const tokensOf = (block: string) => Object.fromEntries([...block.matchAll(/--([\w-]+):\s*([^;]+);/g)].map(([, name, value]) => [name, value.trim()]))
const light = tokensOf(blockOf(':root'))
const dark = { ...light, ...tokensOf(blockOf('.dark')) }

/** A token's colour, through the tokens it names. */
function colour(theme: Record<string, string>, name: string): string {
  const reference = /^var\(--([\w-]+)\)$/.exec(theme[name])
  return reference ? colour(theme, reference[1]) : theme[name]
}

function luminance(hex: string) {
  const [red, green, blue] = [1, 3, 5].map((at) => Number.parseInt(hex.slice(at, at + 2), 16) / 255).map((value) => (value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4))
  return 0.2126 * red + 0.7152 * green + 0.0722 * blue
}
function contrast(one: string, other: string) {
  const [low, high] = [luminance(one), luminance(other)].sort((a, b) => a - b)
  return (high + 0.05) / (low + 0.05)
}

const outlineOf = (svg: string) => /M9\.1 36[^Zz]*Z/.exec(svg)?.[0]

describe('one Io on every surface', () => {
  it('has the same colours in the page, the avatar data and Android', () => {
    expect([light['io-lilac'], light['io-ink'], light['io-porcelain']]).toEqual(['#baacff', '#181425', '#fbfafd'])
    expect(`#${mainBotColor.toString(16)}`).toBe(light['io-lilac'])
    const android = Object.fromEntries([...read('Mobile/android/app/src/main/res/values/colors.xml').matchAll(/name="(\w+)">([^<]+)</g)].map(([, name, value]) => [name, value.toLowerCase()]))
    expect(android).toMatchObject({ lilac: light['io-lilac'], ink: light['io-ink'], accent: light['io-deep'], io_offline: light['io-offline'], window: light.window })
  })

  it('has the same outline in the page, the tab icon, the Mac menu bar and Android', () => {
    const drawn = outlineOf(renderToStaticMarkup(createElement(IoStone)))
    expect(drawn).toBeTruthy()
    for (const path of ['Web/public/favicon.svg', 'Desktop/IoTemplate.svg', 'Mobile/android/app/src/main/res/drawable/io_disconnected.xml', 'Mobile/android/app/src/main/res/drawable/io_launcher.xml']) expect(outlineOf(read(path)), path).toBe(drawn)
  })

  it('asks for one version of the icons and the manifest everywhere, so no surface keeps an old one', () => {
    const versions = new Set<string>()
    for (const path of ['Web/index.html', 'Web/public/manifest.webmanifest', 'Web/public/sw.js', 'Web/src/model/notifications/favicon.ts', 'Web/src/model/notifications/shelf.ts']) {
      const icons = [...read(path).matchAll(/["'](\/(?:favicon|icon-|badge-|apple-touch)[\w.-]*\.(?:png|svg))(?:\?v=(\w+))?["']/g)]
      const shown = path.endsWith('sw.js') ? icons.filter(([, , version]) => version) : icons
      expect(shown.length, path).toBeGreaterThan(0)
      for (const [, , version] of shown) versions.add(version ?? `none in ${path}`)
    }
    versions.add(/manifest\.webmanifest\?v=(\w+)/.exec(read('Web/index.html'))?.[1] ?? 'none on the manifest')
    expect([...versions]).toHaveLength(1)
  })
})

describe('words on Io’s colours', () => {
  const pairs = [
    ['primary-foreground', 'primary'],
    ['primary-foreground', 'new-pill'],
    ['primary-foreground', 'switch-on'],
    ['on-color', 'danger-fill'],
    ['on-color', 'swipe-read'],
    ['on-color', 'swipe-hide'],
    ['on-color', 'swipe-snooze'],
    ['on-color', 'swipe-pin']
  ]
  it.each(pairs)('%s reads on %s in light and dark', (words, fill) => {
    for (const theme of [light, dark]) expect(contrast(colour(theme, words), colour(theme, fill))).toBeGreaterThanOrEqual(4.5)
  })

  it('never puts white on a fill that turns pale in dark mode', () => {
    // Read as text: a class list with both is the mistake, wherever it is.
    const files = import.meta.glob<string>('../../src/**/*.tsx', { eager: true, query: '?raw', import: 'default' })
    expect(Object.keys(files).length).toBeGreaterThan(100)
    const wrong = Object.entries(files).flatMap(([path, text]) =>
      [...text.matchAll(/(["'`])((?:(?!\1).)*)\1/g)]
        .map(([, , classes]) => classes.split(/\s+/))
        .filter((classes) => classes.includes('text-on-color') && classes.some((name) => /^bg-(?:primary|new-line|new-pill|switch-on|danger)$/.test(name)))
        .map((classes) => `${path}: ${classes.join(' ')}`)
    )
    expect(wrong).toEqual([])
  })
})
