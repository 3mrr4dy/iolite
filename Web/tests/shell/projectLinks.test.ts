/** Links under iolite's name go to iolite. Usual Bot is another app: only its credit and the plugin's source name it. */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { firstRunLinks } from '@/features/connect/Welcome'
import { userGuideURL, webGuideURL } from '@/features/settings/About'
import { updateGuideURL } from '@/features/shell/updates'
import { UsualPlugin } from '@/model/plugin'
import { issuesURL } from '@/model/report/problemReport'

const here = import.meta.url
const project = 'https://github.com/3mrr4dy/iolite/'

describe('links to the project', () => {
  it('sends help, updates, issues and the Mac build to iolite’s repository', () => {
    for (const url of [userGuideURL, webGuideURL, updateGuideURL, issuesURL, firstRunLinks.macBuild]) expect(url.startsWith(project), url).toBe(true)
    expect(firstRunLinks.macBuild).toContain('/Desktop/README.md#build-and-check')
  })

  it('names the original project only for its credit and the plugin, and never offers its beta', () => {
    const sources = {
      ...import.meta.glob<string>('../../src/**/*.{ts,tsx}', { eager: true, query: '?raw', import: 'default' }),
      ...import.meta.glob<string>('../../../Desktop/*.swift', { eager: true, query: '?raw', import: 'default' })
    }
    const naming = Object.entries(sources).filter(([, text]) => text.includes('usual-labs/usual-bot'))
    expect(naming.map(([path]) => path.replace('../../src/', '')).sort()).toEqual(['features/settings/pluginsWords.ts', 'lib/project.ts', 'model/plugin.ts'])
    expect(Object.entries(sources).filter(([, text]) => text.includes('testflight.apple.com'))).toEqual([])
    expect(UsualPlugin.source).toBe('usual-labs/usual-bot#Integrations/usual-bot')
  })

  it('links to guides and headings that exist', () => {
    for (const url of [userGuideURL, webGuideURL, updateGuideURL, firstRunLinks.macBuild]) {
      const [path, heading] = url.slice(`${project}blob/main/`.length).split('#')
      const text = readFileSync(fileURLToPath(new URL(`../../../${path}`, here)), 'utf8')
      const headings = [...text.matchAll(/^#+ (.+)$/gm)].map(([, words]) => words.toLowerCase().replace(/[^\w\s-]/g, '').replace(/\s/g, '-'))
      if (heading) expect(headings, url).toContain(heading)
    }
  })
})
