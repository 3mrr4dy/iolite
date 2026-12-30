/**
 * Port of UsualUI/Settings/SettingsView.swift's `about` section: the version, the update link, the
 * guides, the source, licences and credits, and that iolite is independent. On the web the
 * version is the server's image (`/api/app`), and the licences include Hermes's client, which the
 * page carries (Web/vendor/hermes, MIT).
 */
import type { AppInfo } from '@shared/api'
import { useEffect, useState } from 'react'
import hermesLicense from '@vendor/hermes/LICENSE?raw'
import hermesSource from '@vendor/hermes/SOURCE.md?raw'
import { api } from '@/api'
import { IoStone } from '@/components/avatar/IoStone'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { ReportProblemButton } from '@/features/report/ErrorCodeLine'
import { isNewerBuild, updateGuideURL, updateTitle } from '@/features/shell/updates'
import { SettingsActions, SettingsLink, SettingsNote, SettingsSection, SettingsValue } from '@/features/settings/parts'
import { projectURL, upstreamURL } from '@/lib/project'
import { useApp } from '@/model/react'

export const userGuideURL = `${projectURL}/blob/main/docs/guides/user-guide.md`
export const webGuideURL = `${projectURL}/blob/main/docs/guides/web.md`

/** The words that say iolite is its own project. */
export const independenceLine = 'iolite isn’t affiliated with Nous Research.'

/** The version only, as in the apps: every image has its own, and its build is in a problem report. */
export function versionText(build: AppInfo['build']): string {
  return build.build > 0 ? build.version : `${build.version} (built locally)`
}

export function AboutSection() {
  const app = useApp()
  const [latest, setLatest] = useState<AppInfo>(app.info)
  const [licences, setLicences] = useState(false)
  // Asks again on opening, so the update line is today's.
  useEffect(() => {
    if (app.isDemo) return
    let live = true
    api.app().then(
      (info) => live && setLatest(info),
      () => undefined
    )
    return () => {
      live = false
    }
  }, [app])
  const build = app.info.build
  const pageVersion = typeof __APP_VERSION__ === 'string' ? __APP_VERSION__ : build.version
  const stale = isNewerBuild(build, latest.build, pageVersion)
  const update = latest.update && latest.update.build > 0 ? latest.update : null

  return (
    <SettingsSection title="About iolite" footer={independenceLine}>
      <SettingsValue label="Version"><span className="flex items-center gap-2">{versionText(build)}<IoStone className="size-6" /></span></SettingsValue>
      {build.commit && build.commit !== 'local' && <SettingsValue label="Commit">{build.commit.slice(0, 12)}</SettingsValue>}
      {stale && (
        <SettingsActions>
          <span className="min-w-0 flex-1 text-[13px] text-ink">The iolite server was updated since this page opened.</span>
          <Button type="button" size="sm" onClick={() => window.location.reload()}>
            Reload
          </Button>
        </SettingsActions>
      )}
      {update && <SettingsLink href={updateGuideURL}>{`${updateTitle(update, latest.build.version)} How to update`}</SettingsLink>}
      <SettingsLink href={userGuideURL}>User Guide</SettingsLink>
      <SettingsLink href={webGuideURL}>iolite for the Web</SettingsLink>
      <SettingsLink href={projectURL}>Source Code</SettingsLink>
      <ReportProblemButton />
      <button type="button" onClick={() => setLicences(true)} className="flex min-h-11 cursor-pointer items-center px-3.5 py-2 text-left text-[14px] text-ink outline-none hover:bg-selection focus-visible:bg-selection">
        Licenses and Credits
      </button>
      <LicencesDialog open={licences} onOpenChange={setLicences} />
    </SettingsSection>
  )
}

/** The open-source parts the page is built from, and their licences (from each package's own). */
const parts: Array<[string, string]> = [
  ['React and React DOM', 'MIT'],
  ['React Router', 'MIT'],
  ['Radix UI and shadcn/ui', 'MIT'],
  ['Tailwind CSS, tailwind-merge, clsx', 'MIT'],
  ['class-variance-authority', 'Apache-2.0'],
  ['Lucide icons', 'ISC'],
  ['cmdk', 'MIT'],
  ['Sonner', 'MIT'],
  ['Streamdown and its math plugin', 'Apache-2.0'],
  ['Shiki', 'MIT'],
  ['KaTeX', 'MIT'],
  ['use-stick-to-bottom', 'MIT'],
  ['TanStack Virtual', 'MIT'],
  ['dnd kit', 'MIT'],
  ['xterm.js', 'MIT'],
  ['noVNC', 'MPL-2.0'],
  ['idb', 'ISC'],
  ['Hono and ws (the server)', 'MIT']
]

function LicencesDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const tag = /Tag: `([^`]+)`/.exec(hermesSource)?.[1]
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-h-[min(640px,calc(100%-32px))] overflow-y-auto bg-floating shadow-float sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>Licenses and Credits</DialogTitle>
          <DialogDescription>
            iolite is open source under the{' '}
            <a className="underline" href={`${projectURL}/blob/main/LICENSE`} target="_blank" rel="noreferrer">
              Apache License 2.0
            </a>
            , and based on{' '}
            <a className="underline" href={upstreamURL} target="_blank" rel="noreferrer">
              Usual Bot by Usual Labs
            </a>
            . {independenceLine} Hermes and Hermes Agent are names of Nous Research.
          </DialogDescription>
        </DialogHeader>
        <section aria-label="Hermes’s client" className="flex flex-col gap-2 text-[13px]">
          <h3 className="font-semibold text-ink">Hermes Agent’s TypeScript client{tag ? ` (${tag})` : ''}</h3>
          <p className="text-secondary-ink">This page talks to your gateway with code copied unchanged from Hermes Agent, under this license:</p>
          <pre className="rounded-lg bg-code-fill p-3 font-mono text-[11.5px] leading-snug whitespace-pre-wrap text-code-ink">{hermesLicense.trim()}</pre>
        </section>
        <section aria-label="Open-source parts" className="flex flex-col gap-2 text-[13px]">
          <h3 className="font-semibold text-ink">Built with</h3>
          <ul className="flex flex-col divide-y divide-border rounded-lg border border-border">
            {parts.map(([name, licence]) => (
              <li key={name} className="flex items-center justify-between gap-3 px-3 py-1.5">
                <span className="text-ink">{name}</span>
                <span className="text-secondary-ink">{licence}</span>
              </li>
            ))}
          </ul>
          <SettingsNote>Each one’s full license comes with its package, which Web/package.json in the source code lists.</SettingsNote>
        </section>
      </DialogContent>
    </Dialog>
  )
}
