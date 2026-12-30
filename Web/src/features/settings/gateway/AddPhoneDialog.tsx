import { IoStone } from '@/components/avatar/IoStone'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { ConnectPhoneDialog } from '@/features/connectPhone/ConnectPhone'
import { phoneWebApp } from '@/lib/phoneOrigin'

/** The relay client discovers the signed-in gateway from /api/app. It needs the web origin. */
export function AddPhoneDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const address = phoneWebApp()
  if (address) return <ConnectPhoneDialog address={address} open={open} onOpenChange={onOpenChange} />
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="bg-floating shadow-float sm:max-w-[420px]">
        <DialogHeader className="items-center text-center sm:text-center">
          <IoStone className="size-10" />
          <DialogTitle>Connect your iPhone</DialogTitle>
          <DialogDescription>
            Open iolite in your browser at its private Tailscale address to get a code. You can also enter that address in the iPhone app.
          </DialogDescription>
        </DialogHeader>
        <DialogFooter>
          <Button type="button" onClick={() => onOpenChange(false)}>Done</Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
