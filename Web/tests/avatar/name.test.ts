/** The app is "iolite", in lower case even where a sentence starts. Io is the assistant, not the app. */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'

const here = import.meta.url
const read = (path: string) => readFileSync(fileURLToPath(new URL(`../../../${path}`, here)), 'utf8')

describe('the app’s name', () => {
  it('is the same in the tab, the installed app, a push without a title, Android and the Mac window', () => {
    const manifest = JSON.parse(read('Web/public/manifest.webmanifest')) as { name: string; short_name: string }
    const names = {
      tab: /<title>([^<]*)<\/title>/.exec(read('Web/index.html'))?.[1],
      installed: manifest.name,
      homeScreen: manifest.short_name,
      push: /payload\.title \|\| '([^']*)'/.exec(read('Web/public/sw.js'))?.[1],
      android: /name="app_name">([^<]*)</.exec(read('Mobile/android/app/src/main/res/values/strings.xml'))?.[1],
      mac: /\btitle = "([^"]*)"/.exec(read('Desktop/ConversationWindow.swift'))?.[1]
    }
    for (const [place, name] of Object.entries(names)) expect(name, place).toBe('iolite')
  })

  it('is never the old name or capitalised, apart from the upstream credit', () => {
    const sources = {
      ...import.meta.glob<string>('../../{src,server,shared}/**/*.{ts,tsx}', { eager: true, query: '?raw', import: 'default' }),
      ...import.meta.glob<string>('../../../Desktop/*.swift', { eager: true, query: '?raw', import: 'default' }),
      'strings.xml': read('Mobile/android/app/src/main/res/values/strings.xml'),
      'sw.js': read('Web/public/sw.js'),
      'index.html': read('Web/index.html'),
      'manifest.webmanifest': read('Web/public/manifest.webmanifest')
    }
    expect(Object.keys(sources).filter((path) => path.endsWith('.swift')).length).toBeGreaterThan(5)
    const wrong = Object.entries(sources).flatMap(([path, text]) =>
      text
        .split('\n')
        .filter((line) => /Usual Bot|\bI(?:olite|OLITE)\b|\ba iolite/.test(line.replace('Usual Bot by Usual Labs', '')))
        .map((line) => `${path}: ${line.trim()}`)
    )
    expect(wrong).toEqual([])
  })
})
