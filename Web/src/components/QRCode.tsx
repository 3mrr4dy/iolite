/**
 * A link or code as a QR code, dark on light in dark mode too, so phone cameras read it. Drawn with
 * `qrcode`, the library Hermes's own web app uses (its web/package.json at v1.0.2), loaded when
 * first needed.
 */
import { useEffect, useState } from 'react'
import { cn } from '@/lib/utils'

/** `text` as a QR code's image address; `null` while drawing, `'failed'` when it couldn't be. */
export function useQRCode(text: string): string | null | 'failed' {
  const [image, setImage] = useState<string | null | 'failed'>(null)
  useEffect(() => {
    let live = true
    setImage(null)
    import('qrcode')
      .then((qr) => qr.toDataURL(text, { errorCorrectionLevel: 'M', margin: 0, width: 320 }))
      .then(
        (url) => live && setImage(url),
        () => live && setImage('failed')
      )
    return () => {
      live = false
    }
  }, [text])
  return image
}

/**
 * The code on a white card, or `failed`'s words when it couldn't be drawn. `large` is for a phone held
 * at arm's length, with the full quiet zone. `secret` is one that signs somebody in: its picture can't
 * be dragged or copied from a menu, and a dialog's fading copy leaves it out (`SheetMotion`).
 */
export function QRCode({ text, label, failed, large = false, secret = false }: { text: string; label: string; failed: string; large?: boolean; secret?: boolean }) {
  const image = useQRCode(text)
  if (image === 'failed') return <p className="text-center text-[13px] text-secondary-ink">{failed}</p>
  return (
    <div className={cn('grid place-items-center rounded-xl bg-white', large ? 'size-[232px] p-7' : 'size-[188px] p-3.5')}>
      {image && <img src={image} alt={label} draggable={!secret} data-secret={secret || undefined} onContextMenu={secret ? (event) => event.preventDefault() : undefined} className={cn('[image-rendering:pixelated]', large ? 'size-44' : 'size-40')} />}
    </div>
  )
}
