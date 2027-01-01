/** The bare address as a code, for a server that can't sign a phone in by scan yet. It holds no sign-in, so it may be copied and opened. */
import { Check, Copy, ExternalLink } from 'lucide-react'
import { useEffect, useState } from 'react'
import { QRCode } from '@/components/QRCode'
import { Button } from '@/components/ui/button'
import { CodeCard, Step, Steps } from '@/features/connectPhone/layout'
import { copyText } from '@/features/shell/chatLinks'

/** `address`: from `phoneWebApp`, which vouches for it. */
export function AddressCode({ address }: { address: string }) {
  return (
    <>
      <CodeCard
        code={<QRCode large text={address} label={`QR code that opens ${address}`} failed="iolite couldn’t draw the code. Copy the link instead." />}
      >
        <Steps>
          <Step number={1} title="Turn on Tailscale on your phone">
            Use the same private network as your server.
          </Step>
          <Step number={2} title="Scan the code">
            Tap Scan Code in the iolite app. For the browser, use your phone’s Camera.
          </Step>
          <Step number={3} title="Sign in on your phone">
            This server can’t do it by scan until it’s updated. The code holds only the address.
          </Step>
        </Steps>
      </CodeCard>
      <LinkFallback address={address} />
    </>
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
