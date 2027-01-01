import { type ReactNode, useEffect, useState } from 'react'
import { desktop, desktopAction, desktopDemo, watchDesktopConnection } from '@/desktop'
import { api, ApiFailure } from '@/api'
import { IoStone } from '@/components/avatar/IoStone'
import { Button } from '@/components/ui/button'
import { Skeleton } from '@/components/ui/skeleton'
import { Toaster } from '@/components/ui/sonner'
import { TooltipProvider } from '@/components/ui/tooltip'
import { ConnectPhoneDialog } from '@/features/connectPhone/ConnectPhone'
import { ConnectView } from '@/features/connect/ConnectView'
import { SetupScanButton } from '@/features/connect/SetupScan'
import { PageStartHosts } from '@/features/connect/StartHosts'
import { FirstRunFlow } from '@/features/connect/Welcome'
import { CloudMachinesSection } from '@/features/settings/gateway/CloudMachinesSection'
import { loadAppInfo } from '@/features/notifications/pwa'
import { routeGatewayId, parseRoute } from '@/features/shell/routes'
import { Shell } from '@/features/shell/Shell'
import { gatewayName, SignOutDialog } from '@/features/sidebar/GatewayStatusButton'
import { AppModel } from '@/model/AppModel'
import { finishSignOut, readSignedIn } from '@/model/browserSession'
import { firstRun } from '@/model/firstRun'
import { useModel } from '@/model/observable'
import { gatewaySetups } from '@/model/setup/gatewaySetup'
import { AppProvider } from '@/model/react'

/**
 * Loads what the server knows (gateways, build, update) into the app model, then shows sign-in
 * until a gateway is signed in, and the app after that. Demo mode (`USUALBOT_DEMO=1`) never connects.
 */
export function App() {
  const [app, setApp] = useState<AppModel | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const [needsSignIn, setNeedsSignIn] = useState(false)
  const [showPhone, setShowPhone] = useState(false)

  useEffect(() => {
    if (!desktop) return
    const open = (event: Event) => {
      event.preventDefault()
      setShowPhone(true)
    }
    document.addEventListener('iolite-connect-phone', open)
    return () => document.removeEventListener('iolite-connect-phone', open)
  }, [])

  useEffect(() => {
    let made: AppModel | null = null
    let cancelled = false
    let unwatch: (() => void) | undefined
    // The last answer kept in this browser when the server can't be reached: the offline copy still shows.
    const source = desktopDemo
      ? Promise.resolve({ demo: true, gateways: [], allowedGateways: [], build: { build: 0, commit: 'demo', version: 'demo' } })
      : finishSignOut().then(() => loadAppInfo(() => readSignedIn(api.app)))
    // Only the demo needs its made-up gateways' code.
    const opening = source.then(async (info) => ({ info, demo: info.demo ? await import('@/demo') : null }))
    opening.then(
      ({ info, demo }) => {
        if (cancelled) return
        made = demo ? demo.createDemoApp(info) : new AppModel(info)
        made.start()
        // The demo's switches for You're In and the first Bot (`?demo-youre-in`, `?demo-first-bot`).
        if (made.isDemo) firstRun(made).showDemo(new URLSearchParams(window.location.search), made.active?.id ?? null)
        // A link or a reload names its gateway: go there before the stored one gets far connecting.
        const linked = routeGatewayId(parseRoute(window.location.pathname))
        if (linked) made.switchTo(linked)
        // For looking at the model from a headless browser while developing.
        if (import.meta.env.DEV) (window as { usualBot?: AppModel }).usualBot = made
        unwatch = watchDesktopConnection(made)
        setApp(made)
        desktopAction('ready')
      },
      (error: unknown) => {
        if (cancelled) return
        if (error instanceof ApiFailure && error.status === 401) {
          if (desktop) {
            setNeedsSignIn(true)
            desktopAction('expired')
          } else if (error.code === 'sign_in') {
            window.location.replace('/login?next=' + encodeURIComponent(window.location.pathname))
            return
          }
        }
        setProblem(error instanceof ApiFailure ? error.message : 'Can’t reach the iolite server.')
      }
    )
    return () => {
      cancelled = true
      unwatch?.()
      made?.stop()
    }
  }, [])

  return (
    <TooltipProvider>
      {app ? (
        <AppProvider app={app}>
          <Screen app={app} />
          <PageStartHosts />
        </AppProvider>
      ) : desktop && problem ? (
        <main className="grid h-full place-items-center bg-pane px-6 text-ink">
          <section className="max-w-sm text-center">
            <IoStone className="mx-auto mb-4 size-16" state={needsSignIn ? 'ready' : 'disconnected'} />
            <h1 className="text-lg font-semibold">{needsSignIn ? 'Welcome to iolite' : 'Can’t reach iolite'}</h1>
            <p role="status" className="my-3 text-sm leading-relaxed text-secondary-ink">
              {needsSignIn ? 'Sign in with your Hermes account to open your conversations.' : 'Check your private connection to Hermes, then try again.'}
            </p>
            <Button className="mt-2" data-mac-sign-in={needsSignIn ? true : undefined} onClick={() => desktopAction(needsSignIn ? 'signin' : 'retry')}>
              {needsSignIn ? 'Sign In' : 'Try Again'}
            </Button>
          </section>
        </main>
      ) : desktop ? (
        <div className="flex h-full bg-pane" role="status" aria-label="Opening iolite">
          <div aria-hidden="true" className="w-[250px] shrink-0 space-y-6 border-e border-border bg-window p-5">
            <Skeleton className="mb-10 h-7 w-16 rounded-full" />
            {[32, 24, 28, 20].map((width) => (
              <div key={width} className="flex items-center gap-3">
                <Skeleton className="size-8 rounded-full" />
                <Skeleton className="h-3" style={{ width: width * 4 }} />
              </div>
            ))}
          </div>
          <div aria-hidden="true" className="flex min-w-0 flex-1 flex-col items-center justify-between p-4">
            <Skeleton className="h-9 w-28 rounded-full" />
            <Skeleton className="h-12 w-full max-w-3xl rounded-full" />
          </div>
        </div>
      ) : (
        <div className="flex h-full flex-col items-center justify-center gap-5 px-6 text-secondary-ink">
          <div role="status" className="flex max-w-sm flex-col items-center gap-4 text-center">
            <IoStone className="size-14" state={problem ? 'disconnected' : 'ready'} />
            {problem ? <p>{problem}</p> : <span className="sr-only">Opening iolite</span>}
          </div>
          {problem && <Button onClick={() => window.location.reload()}>Try Again</Button>}
        </div>
      )}
      {showPhone && <ConnectPhoneDialog demo={app?.isDemo ?? desktopDemo} open onOpenChange={setShowPhone} />}
      <Toaster />
    </TooltipProvider>
  )
}

function PlainScreen({ state, text, children }: { state: 'ready' | 'disconnected'; text: string; children: ReactNode }) {
  return (
    <main className="flex h-full flex-col items-center justify-center gap-5 bg-pane px-6 text-secondary-ink">
      <IoStone className="size-14" state={state} />
      <p role="status" className="max-w-sm text-center leading-relaxed">
        {text}
      </p>
      <div className="flex flex-wrap justify-center gap-2">{children}</div>
    </main>
  )
}

/** Instead of the connect screen where the server's gateways can't be changed: it can only wait for a sign-in made on the server. */
function SignedOutGateways({ app }: { app: AppModel }) {
  const [signingOut, setSigningOut] = useState(false)
  const other = app.signedIn.find((gateway) => gateway.id !== app.connect?.gatewayId)
  const ended = app.gateways.find((gateway) => gateway.id === app.connect?.gatewayId)
  const which = ended ? gatewayName(ended) : 'Hermes'
  return (
    <PlainScreen state="disconnected" text={`The iolite server is signed out of ${which}. That has to be set right on the server. Then try again here.`}>
      <Button onClick={() => window.location.reload()}>Try Again</Button>
      {other && (
        <Button variant="secondary" onClick={() => app.switchTo(other.id)}>
          Switch to {gatewayName(other)}
        </Button>
      )}
      <Button variant="secondary" onClick={() => setSigningOut(true)}>
        Sign Out…
      </Button>
      <SignOutDialog app={app} gatewayId="" name="" open={signingOut} onOpenChange={setSigningOut} />
    </PlainScreen>
  )
}

/** Sign-in while the app asks for it (nothing signed in, Add Gateway, a sign-in that ended), the app otherwise. */
export function Screen({ app }: { app: AppModel }) {
  useModel(app)
  const setups = useModel(gatewaySetups(app))
  const reload = () => void app.reload()
  if (app.signingOut === 'done' || app.signingOut === 'changed') {
    return (
      <div role="status" className="flex h-full flex-col items-center justify-center gap-4 px-6 text-center text-secondary-ink">
        <IoStone className="size-14" state="ready" />
        {app.signingOut === 'done' ? 'Signing out…' : 'Opening iolite…'}
      </div>
    )
  }
  if (app.signingOut === 'unsure') {
    return (
      <PlainScreen state="disconnected" text="Couldn’t confirm that you’re signed out here. Your chats stay hidden until the server answers, and nothing has been deleted.">
        <Button disabled={app.askingAgain} onClick={() => void app.signOut()}>
          {app.askingAgain ? 'Trying…' : 'Try Again'}
        </Button>
      </PlainScreen>
    )
  }
  if (app.signingOut === 'expired') {
    return (
      <PlainScreen state="disconnected" text="Your sign-in here ended. What you were writing is kept for when you sign in again.">
        <Button onClick={() => app.signInAgain()}>Sign In</Button>
      </PlainScreen>
    )
  }
  if (app.showsConnect && app.gatewaysFixed) return <SignedOutGateways app={app} />
  const info = { ...app.info, gateways: app.gateways }
  // The Welcome when this server keeps no gateway, and in the demo with `?demo-welcome`.
  const welcomes = app.isDemo ? new URLSearchParams(window.location.search).has('demo-welcome') : app.showsConnect && app.gateways.length === 0 && app.returnGatewayId === null
  if (welcomes) return <FirstRunFlow app={app} info={info} onChange={reload} />
  if (app.showsConnect) {
    const ended = app.connect?.gatewayId ? app.gateways.find((gateway) => gateway.id === app.connect?.gatewayId) : undefined
    const adding = app.connect?.gatewayId === null && app.returnGatewayId !== null
    return (
      <ConnectView
        key={`${app.connect?.gatewayId ?? 'new'}:${app.connect?.problem ?? ''}:${setups.acceptedCount}`}
        info={info}
        onChange={reload}
        gateway={ended}
        notice={app.connect?.problem ?? null}
        adding={adding}
        onCancel={app.returnGatewayId ? () => app.cancelAddingGateway() : undefined}
        setup={ended ? null : setups.accepted}
        onSetupUsed={() => setups.used()}
        footer={
          <>
            <SetupScanButton app={app} />
            {/* Add Gateway: the machines the gateway it left lists. Its Nous sign-in isn't offered here. */}
            {adding && <CloudMachinesSection app={app} offersSignIn={false} />}
          </>
        }
      />
    )
  }
  return <Shell />
}
