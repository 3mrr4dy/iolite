/** What the Connect Phone dialog shows while a phone can sign in by scanning (`PhonePairing`). */
import { RotateCw } from 'lucide-react'
import { type ReactNode, useEffect, useState } from 'react'
import { IoStone } from '@/components/avatar/IoStone'
import { QRCode } from '@/components/QRCode'
import { Button } from '@/components/ui/button'
import { demoPairingAPI } from '@/demo/phonePairing'
import { desktop, desktopAction } from '@/desktop'
import { AddressCode } from '@/features/connectPhone/AddressCode'
import { CodeCard, Step, Steps } from '@/features/connectPhone/layout'
import { phoneWebApp } from '@/lib/phoneOrigin'
import { useModel } from '@/model/observable'
import { pairingAPI, type PairingProblem } from '@/model/pairing/pairingAPI'
import { PhonePairing } from '@/model/pairing/phonePairing'

const problems: Record<Exclude<PairingProblem, 'older'>, { title: string; text: string }> = {
  signIn: { title: 'Sign in again', text: 'Your iolite sign-in ended. Sign in, then make a new code.' },
  refused: { title: 'Not allowed', text: 'This sign-in can’t connect a phone.' },
  busy: { title: 'Too many codes', text: 'Wait a minute, then try again.' },
  offline: { title: 'Can’t reach iolite', text: 'Check your connection, then try again.' },
  address: { title: 'Unexpected address', text: 'The server named a phone address this copy of iolite doesn’t trust, so there’s no code. Check the server’s private address.' },
  server: { title: 'Couldn’t make a code', text: 'Something went wrong on the server. Try again in a moment.' }
}

/** Opening the dialog is what asks for a code. It outlives `open` by the dialog's fade, without the code. */
export function PairingCode({ demo, open, onDone }: { demo: boolean; open: boolean; onDone: () => void }) {
  const [pairing] = useState(() => (demo ? new PhonePairing(demoPairingAPI, null) : new PhonePairing(pairingAPI)))
  const { state } = useModel(pairing)

  useEffect(() => {
    if (!open) return
    const seen = () => pairing.setVisible(!document.hidden)
    const leaving = () => pairing.leave()
    seen()
    pairing.start()
    document.addEventListener('visibilitychange', seen)
    window.addEventListener('pagehide', leaving)
    return () => {
      document.removeEventListener('visibilitychange', seen)
      window.removeEventListener('pagehide', leaving)
      pairing.close()
    }
  }, [pairing, open])

  const again = () => pairing.start()

  if (state.kind === 'paired') {
    return (
      <Outcome stone="done" title="Your phone is connected" text="It’s signed in to iolite. You can close this.">
        <Button type="button" variant="outline" onClick={again}>
          Connect Another
        </Button>
        <Button type="button" onClick={onDone}>
          Done
        </Button>
      </Outcome>
    )
  }
  if (state.kind === 'problem') {
    if (state.problem === 'older') return <OlderServer />
    const { title, text } = problems[state.problem]
    const signIn = state.problem === 'signIn'
    return (
      <Outcome stone="disconnected" title={title} text={text}>
        {signIn && (
          // The website's own guard asks for the sign-in when the page loads again.
          <Button type="button" onClick={() => (desktop ? desktopAction('signin') : window.location.reload())}>
            Sign In
          </Button>
        )}
        <Button type="button" variant={signIn ? 'outline' : 'default'} onClick={again}>
          Try Again
        </Button>
      </Outcome>
    )
  }

  return (
    <>
      <CodeCard
        code={
          state.kind === 'ready' ? (
            <QRCode secret large text={state.link} label="QR code that signs your phone in" failed="iolite couldn’t draw the code. Try a new one." />
          ) : state.kind === 'expired' ? (
            <div className="flex flex-col items-center gap-3 text-center">
              <p className="text-[14px] font-medium text-ink">This code expired</p>
              <Button type="button" onClick={again}>
                <RotateCw aria-hidden="true" />
                New Code
              </Button>
            </div>
          ) : state.kind === 'starting' ? (
            <IoStone className="size-14" state="working" />
          ) : null
        }
      >
        <Steps>
          <Step number={1} title="Open iolite on your phone">
            Keep Tailscale on, so it can reach your server.
          </Step>
          <Step number={2} title="Tap Scan Code">
            Use the scanner in the app, not your phone’s Camera.
          </Step>
          <Step number={3} title="Point it at this code">
            Your phone signs in by itself. No password.
          </Step>
        </Steps>
      </CodeCard>
      <div className="flex min-h-9 flex-wrap items-center justify-between gap-x-4 gap-y-2 border-t border-border pt-4 text-[13px] text-secondary-ink">
        <p>{demo ? 'This is the demo, so the code connects nothing.' : 'Works once, for one phone. Don’t share a picture of it.'}</p>
        {state.kind === 'ready' && (
          <div className="flex items-center gap-2">
            <span role="timer" className="tabular-nums">
              Expires in {clock(state.secondsLeft)}
            </span>
            <Button type="button" variant="ghost" size="sm" onClick={again}>
              <RotateCw aria-hidden="true" />
              New Code
            </Button>
          </div>
        )}
      </div>
      <p role="status" className="sr-only">
        {state.kind === 'ready' ? 'The code is ready. Waiting for your phone.' : state.kind === 'expired' ? 'This code expired.' : state.kind === 'starting' ? 'Making a code.' : ''}
      </p>
    </>
  )
}

const clock = (seconds: number) => `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`

function Outcome({ stone, title, text, children }: { stone: 'done' | 'disconnected'; title: string; text: string; children: ReactNode }) {
  return (
    <div className="flex min-h-[264px] flex-col items-center justify-center gap-4 text-center">
      <IoStone className="size-14" state={stone} />
      <div role="status" className="flex max-w-sm flex-col gap-1">
        <p className="text-[16px] font-semibold text-ink">{title}</p>
        <p className="text-[13px] leading-snug text-secondary-ink">{text}</p>
      </div>
      <div className="flex flex-wrap justify-center gap-2 pointer-coarse:*:min-h-11">{children}</div>
    </div>
  )
}

/** A server from before pairing: the bare address, as long as there's one to trust. */
function OlderServer() {
  const address = phoneWebApp()
  if (address) return <AddressCode address={address} />
  return (
    <p role="status" className="py-6 text-center text-[13px] leading-relaxed text-secondary-ink">
      This server can’t connect a phone by scan until it’s updated. Until then, open its private https address on your phone (it ends in .ts.net) and sign in there.
    </p>
  )
}
