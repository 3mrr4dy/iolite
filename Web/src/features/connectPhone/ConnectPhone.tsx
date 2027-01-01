/** The relay iPhone client and the phone browser both start at the bare web origin. */
import { Check, Copy, ExternalLink, QrCode } from 'lucide-react'
import { type ReactNode, useEffect, useState } from 'react'
import { desktop } from '@/desktop'
import { IoStone } from '@/components/avatar/IoStone'
import { QRCode } from '@/components/QRCode'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { SettingsNote, SettingsSection } from '@/features/settings/parts'
import { copyText } from '@/features/shell/chatLinks'
import { phoneWebApp } from '@/lib/phoneOrigin'

/** `address`: from `phoneWebApp`, which vouches for it. */
export function ConnectPhoneDialog({ address, open, onOpenChange }: { address: string; open: boolean; onOpenChange: (open: boolean) => void }) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="gap-5 bg-floating shadow-float sm:max-w-[640px]">
        <DialogHeader className="pe-8">
          <div className="flex items-center gap-3">
            <IoStone className="size-10 shrink-0" />
            <div className="flex min-w-0 flex-col gap-0.5">
              <DialogTitle>Connect your phone</DialogTitle>
              <DialogDescription>Use iolite on your iPhone or open it in your phone’s browser.</DialogDescription>
            </div>
          </div>
        </DialogHeader>
        <div className="flex flex-col items-center gap-5 sm:flex-row sm:items-stretch sm:gap-6">
          <div className="grid shrink-0 place-items-center rounded-card bg-selection p-4">
            <QRCode large text={address} label={`QR code that opens ${address}`} failed="iolite couldn’t draw the code. Copy the link instead." />
          </div>
          <ol className="flex w-full min-w-0 flex-1 flex-col justify-center gap-4">
            <Step number={1} title="Turn on Tailscale on your phone">
              Use the same private network as your server.
            </Step>
            <Step number={2} title="Scan the code">
              Tap Scan Code in iolite on your iPhone. For the browser, use your phone’s Camera.
            </Step>
            <Step number={3} title="Sign in if you’re asked">
              The code holds only the address, never your sign-in or chats.
            </Step>
          </ol>
        </div>
        <LinkFallback key={String(open)} address={address} />
      </DialogContent>
    </Dialog>
  )
}

function Step({ number, title, children }: { number: number; title: string; children: ReactNode }) {
  return (
    <li className="flex gap-3">
      <span aria-hidden="true" className="grid size-6 shrink-0 place-items-center rounded-full bg-primary text-[12px] font-semibold text-primary-foreground">
        {number}
      </span>
      <div className="flex min-w-0 flex-col gap-0.5">
        <p className="text-[14px] leading-6 font-medium text-ink">{title}</p>
        <p className="text-[13px] leading-snug text-secondary-ink">{children}</p>
      </div>
    </li>
  )
}

/** The address to read, copy or open, for a phone whose camera won't scan. */
function LinkFallback({ address }: { address: string }) {
  const [copy, setCopy] = useState<'copied' | 'failed' | null>(null)
  useEffect(() => {
    if (copy !== 'copied') return
    const timer = setTimeout(() => setCopy(null), 2500)
    return () => clearTimeout(timer)
  }, [copy])
  const copied = copy === 'copied'
  return (
    <div className="flex flex-col gap-3 border-t border-border pt-4">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center">
        <p dir="ltr" className="min-w-0 flex-1 text-[13px] text-ink select-text [overflow-wrap:anywhere]">
          {address}
        </p>
        <div className="flex shrink-0 gap-2 *:flex-1 pointer-coarse:*:min-h-11">
          <Button asChild variant="outline">
            <a href={address} target="_blank" rel="noreferrer">
              <ExternalLink aria-hidden="true" />
              Open
              <span className="sr-only">in the browser</span>
            </a>
          </Button>
          <Button type="button" onClick={() => void copyText(address).then((done) => setCopy(done ? 'copied' : 'failed'))}>
            {copied ? <Check aria-hidden="true" /> : <Copy aria-hidden="true" />}
            {copied ? 'Copied' : 'Copy Link'}
          </Button>
        </div>
      </div>
      <p role="status" className={copy === 'failed' ? 'text-[13px] text-danger' : 'sr-only'}>
        {copied ? 'Link copied' : copy === 'failed' ? 'Couldn’t copy the link. Select the address and copy it.' : ''}
      </p>
      <p className="text-[12.5px] leading-snug text-secondary-ink">To keep iolite handy, choose Add to Home Screen in your phone’s browser.</p>
    </div>
  )
}

/** Settings › General: the way in, or what's missing for one. */
export function ConnectPhoneSection() {
  const [open, setOpen] = useState(false)
  const address = phoneWebApp()
  return (
    <SettingsSection title="Your phone">
      {address ? (
        <div className="flex flex-wrap items-center gap-3 px-3.5 py-2.5">
          <div className="min-w-[155px] flex-1">
            <p className="text-sm text-ink">Open iolite on your phone</p>
            <p className="text-xs text-secondary-ink">One code for the iPhone app and your phone’s browser.</p>
          </div>
          <Button type="button" size="sm" variant="outline" onClick={() => setOpen(true)}>
            <QrCode aria-hidden="true" />
            Connect Phone by QR…
          </Button>
          <ConnectPhoneDialog address={address} open={open} onOpenChange={setOpen} />
        </div>
      ) : (
        <SettingsNote>
          {desktop
            ? 'This copy of iolite was built without a phone address. On your phone, open the server’s https address on Tailscale (it ends in .ts.net).'
            : 'This page has no private address a phone can open. Open iolite at its https address on Tailscale (it ends in .ts.net) to get a code here.'}
        </SettingsNote>
      )}
    </SettingsSection>
  )
}
