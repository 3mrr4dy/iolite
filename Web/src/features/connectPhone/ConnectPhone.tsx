/** Connect Phone by QR: the one dialog every way in opens, on the web and the Mac, and its row in Settings. */
import { QrCode } from 'lucide-react'
import { useState } from 'react'
import { IoStone } from '@/components/avatar/IoStone'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { PairingCode } from '@/features/connectPhone/PairingCode'
import { SettingsSection } from '@/features/settings/parts'

export function ConnectPhoneDialog({ demo = false, open, onOpenChange }: { demo?: boolean; open: boolean; onOpenChange: (open: boolean) => void }) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="gap-5 bg-floating shadow-float sm:max-w-[640px]">
        <DialogHeader className="pe-8">
          <div className="flex items-center gap-3">
            <IoStone className="size-10 shrink-0" />
            <div className="flex min-w-0 flex-col gap-0.5">
              <DialogTitle>Connect your phone</DialogTitle>
              <DialogDescription>Scan once to use iolite on your phone.</DialogDescription>
            </div>
          </div>
        </DialogHeader>
        <PairingCode demo={demo} open={open} onDone={() => onOpenChange(false)} />
      </DialogContent>
    </Dialog>
  )
}

export function ConnectPhoneButton({ demo }: { demo?: boolean }) {
  const [open, setOpen] = useState(false)
  return (
    <>
      <Button type="button" size="sm" variant="outline" onClick={() => setOpen(true)}>
        <QrCode aria-hidden="true" />
        Connect Phone by QR…
      </Button>
      <ConnectPhoneDialog demo={demo} open={open} onOpenChange={setOpen} />
    </>
  )
}

/** Settings › General. */
export function ConnectPhoneSection({ demo }: { demo?: boolean }) {
  return (
    <SettingsSection title="Your phone">
      <div className="flex flex-wrap items-center gap-3 px-3.5 py-2.5">
        <div className="min-w-[155px] flex-1">
          <p className="text-sm text-ink">Use iolite on your phone</p>
          <p className="text-xs text-secondary-ink">Scan one code in the iolite app. No address or password to type.</p>
        </div>
        <ConnectPhoneButton demo={demo} />
      </div>
    </SettingsSection>
  )
}
