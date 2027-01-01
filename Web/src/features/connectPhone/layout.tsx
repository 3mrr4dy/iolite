/** The picture beside its steps, the same for both kinds of code so the dialog doesn't jump between them. */
import type { ReactNode } from 'react'

export function CodeCard({ code, children }: { code: ReactNode; children: ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-5 sm:flex-row sm:items-stretch sm:gap-6">
      <div className="grid min-h-[264px] w-[264px] shrink-0 place-items-center rounded-card bg-selection p-4">{code}</div>
      {children}
    </div>
  )
}

export function Steps({ children }: { children: ReactNode }) {
  return <ol className="flex w-full min-w-0 flex-1 flex-col justify-center gap-4">{children}</ol>
}

export function Step({ number, title, children }: { number: number; title: string; children: ReactNode }) {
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
