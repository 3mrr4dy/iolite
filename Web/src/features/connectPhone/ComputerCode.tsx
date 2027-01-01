/** A code to type in another computer's browser, and where. It signs somebody in, so nothing here copies or opens it. */
import { Step, Steps } from '@/features/connectPhone/layout'

/** Shown 4+4+4, as it's read aloud. `data-secret` keeps it out of the dialog's fading copy (`SheetMotion`). */
export function TypedCode({ code }: { code: string }) {
  return (
    <p data-secret dir="ltr" translate="no" className="font-mono text-[24px] font-semibold whitespace-nowrap text-ink select-none">
      {code.match(/.{4}/g)?.join(' ')}
    </p>
  )
}

/** `address`: from `publicOrigin`, never the server's own word for it. */
export function ComputerSteps({ address }: { address: string }) {
  return (
    <Steps>
      <Step number={1} title="Open this address there">
        <bdi dir="ltr" translate="no" className="text-ink [overflow-wrap:anywhere]">
          {new URL(address).host}
        </bdi>
      </Step>
      <Step number={2} title="Type this code">
        Check that the address is exactly the same first.
      </Step>
      <Step number={3} title="Wait for iolite to open">
        It signs in by itself. Use a computer you trust.
      </Step>
    </Steps>
  )
}
