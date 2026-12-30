/**
 * Port of UsualUI/Thread/ModelPicker.swift (`ModelButton`) and `ModelPicking` with its alerts from
 * ModelControls.swift: the model a chat runs on, as a button that opens the one panel to change it
 * (`ModelPanel`). A popover from the button; on a phone, a sheet from the bottom.
 */
import { ChevronDown, ChevronsUpDown, Cpu } from 'lucide-react'
import { type ComponentProps, type ReactNode, useCallback, useState } from 'react'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle
} from '@/components/ui/alert-dialog'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle } from '@/components/ui/sheet'
import { authorOf, otherAuthor } from '@/features/composer/modelAuthors'
import { levelLabel, shortModel, thinkingOf } from '@/features/composer/modelChoices'
import { AuthorIcon, ProviderIcon } from '@/features/composer/modelMarks'
import { ModelPanel, type ModelPanelProps } from '@/features/composer/ModelPanel'
import { cn } from '@/lib/utils'
import type { ChatModel, ModelHolder, ModelSwitch } from '@/model/chat/chatModel'
import type { AgentDetails } from '@/model/contact'

interface Pick {
  model: string
  provider: string
  message: string
  /** Asked while making it the Bot's default, not while switching this chat. */
  asDefault: boolean
}

/**
 * Switching a chat's model or saving it as the Bot's default can need a yes first (an expensive
 * model) or fail. The open panel asks and says so itself; `alerts` does once it's closed.
 */
export function useModelPicking(thread: ModelHolder) {
  const [confirming, setConfirming] = useState<Pick | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const [pending, setPending] = useState<{ model: string; provider: string } | null>(null)
  const [hosted, setHosted] = useState(false)
  /** The panel is open. Closing it on a question is a no. */
  const host = useCallback(() => {
    setHosted(true)
    return () => {
      setHosted(false)
      setConfirming(null)
      setProblem(null)
    }
  }, [])
  const run = async (asked: Omit<Pick, 'message'>, change: () => Promise<ModelSwitch>) => {
    setConfirming(null)
    setProblem(null)
    setPending({ model: asked.model, provider: asked.provider })
    const result = await change().finally(() => setPending(null))
    if (result.kind === 'needsConfirmation') setConfirming({ ...asked, message: result.message })
    else if (result.kind === 'failed') setProblem(result.message)
  }
  const switchTo = (model: string, provider: string, confirmed = false) => run({ model, provider, asDefault: false }, () => thread.setModel(model, provider, confirmed))
  const makeDefault = async (confirmed = false) => {
    const current = thread.model
    if (current) await run({ model: current.name, provider: current.provider, asDefault: true }, () => thread.makeModelDefault(confirmed))
  }
  const answer = (yes: boolean) => {
    if (yes && confirming) void (confirming.asDefault ? makeDefault(true) : switchTo(confirming.model, confirming.provider, true))
    else setConfirming(null)
  }
  const alerts = (
    <>
      <AlertDialog open={confirming !== null && !hosted} onOpenChange={(open) => !open && setConfirming(null)}>
        <AlertDialogContent className="bg-floating shadow-float">
          {confirming && (
            <>
              <AlertDialogHeader>
                <AlertDialogTitle>{confirming.asDefault ? `Make ${shortModel(confirming.model)} the default?` : `Switch to ${shortModel(confirming.model)}?`}</AlertDialogTitle>
                <AlertDialogDescription>{confirming.message}</AlertDialogDescription>
              </AlertDialogHeader>
              <AlertDialogFooter>
                <AlertDialogCancel>{confirming.asDefault ? 'Cancel' : `Keep ${shortModel(thread.model?.name ?? '')}`}</AlertDialogCancel>
                <AlertDialogAction onClick={() => answer(true)}>
                  {confirming.asDefault ? 'Make Default' : 'Switch'}
                </AlertDialogAction>
              </AlertDialogFooter>
            </>
          )}
        </AlertDialogContent>
      </AlertDialog>
      <AlertDialog open={problem !== null && !hosted} onOpenChange={(open) => !open && setProblem(null)}>
        <AlertDialogContent className="bg-floating shadow-float">
          <AlertDialogHeader>
            <AlertDialogTitle>Couldn’t change the model</AlertDialogTitle>
            <AlertDialogDescription>{problem}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogAction>OK</AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  )
  return { switchTo, makeDefault, answer, dismissProblem: () => setProblem(null), host, pending, question: confirming, problem, alerts }
}

export type ModelPicking = ReturnType<typeof useModelPicking>

interface ModelButtonProps {
  thread: ModelHolder & { loadModels?: () => Promise<unknown> }
  model: ChatModel
  agentName: string
  agentDefault: AgentDetails | undefined
  picking: ModelPicking
  /** The phone's profile: a whole row, its name and icon with the model as its value. */
  asRow?: boolean
}

/** The provider's name, or its ID until the catalogue has arrived. */
const providerName = (thread: ModelHolder, slug: string) => thread.modelProviders.find((item) => item.slug === slug)?.name ?? slug

/** Who made the chat's model, as its icon. */
export function ChatModelIcon({ thread, model, size }: { thread: ModelHolder; model: ChatModel; size: number }) {
  const provider = thread.modelProviders.find((item) => item.slug === model.provider) ?? { slug: model.provider, name: model.provider, models: [] }
  const author = authorOf(provider, model.name)
  return author.id === otherAuthor.id ? <ProviderIcon slug={provider.slug} name={provider.name} size={size} /> : <AuthorIcon author={author} size={size} />
}

/** "Model" with who serves it: the same model can come from several. */
export function ModelLabel({ thread, model }: { thread: ModelHolder; model: ChatModel }) {
  return (
    <span className="flex min-w-0 flex-1 flex-col gap-0.5">
      Model
      {model.provider && (
        <span className="flex min-w-0 items-center gap-1.5 text-[12px] text-secondary-ink">
          <ProviderIcon slug={model.provider} name={providerName(thread, model.provider)} size={16} />
          <span className="sr-only">Served by</span>
          <bdi className="min-w-0 text-start leading-4 [overflow-wrap:anywhere]">{providerName(thread, model.provider)}</bdi>
        </span>
      )}
    </span>
  )
}

/** The level a model's button names beside it: one that was picked, or that the gateway says is in use. */
export function shownLevel(thread: ModelHolder, model: ChatModel): string | null {
  const thinking = thinkingOf(thread.modelProviders, model)
  return thinking.kind === 'choice' && thinking.current ? levelLabel(thread.modelProviders, model, thinking.current) : null
}

/** The model in use as a quiet button: its maker's mark, its name and how hard it thinks. */
export function ModelTrigger({ thread, model, children, className, ...props }: ComponentProps<'button'> & { thread: ModelHolder; model: ChatModel | null }) {
  const level = model && shownLevel(thread, model)
  return (
    <button
      type="button"
      {...props}
      className={cn(
        'flex h-8 min-w-0 cursor-pointer items-center gap-1.5 rounded-full px-2 text-[13px] text-ink outline-none hover:bg-ink/6 focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-expanded:bg-ink/8 disabled:cursor-default disabled:opacity-60 motion-safe:transition-colors motion-safe:duration-100 pointer-coarse:h-11',
        className
      )}
    >
      {model ? (
        <>
          <ChatModelIcon thread={thread} model={model} size={20} />
          <bdi className="truncate">{shortModel(model.name)}</bdi>
          {level && <bdi className="shrink-0 text-secondary-ink">{level}</bdi>}
        </>
      ) : 'Choose a model'}
      {children}
      <ChevronDown className="size-3.5 shrink-0 text-secondary-ink" aria-hidden="true" />
    </button>
  )
}

interface ModelMenuProps extends Omit<ModelPanelProps, 'dismiss'> {
  open: boolean
  onOpenChange: (open: boolean) => void
  /** What opens it. A phone's opens the sheet itself. */
  trigger?: ReactNode
  align?: 'start' | 'end'
}

/** The panel where it fits: from its button, or up from the bottom of a phone. */
export function ModelMenu({ open, onOpenChange, trigger, align = 'end', ...panel }: ModelMenuProps) {
  const content = <ModelPanel {...panel} dismiss={() => onOpenChange(false)} />
  if (panel.phone) {
    return (
      <>
        {trigger}
        <Sheet open={open} onOpenChange={onOpenChange}>
          <SheetContent
            side="bottom"
            // The list first: the keyboard waits for a tap on the search.
            onOpenAutoFocus={(event) => {
              event.preventDefault()
              ;(event.currentTarget as HTMLElement).focus()
            }}
            className="max-h-[72dvh] gap-0 overflow-y-auto rounded-t-[18px] bg-floating p-0 pb-[env(safe-area-inset-bottom)]"
          >
            <SheetHeader className="shrink-0 pb-0">
              <SheetTitle>Model</SheetTitle>
              <SheetDescription className="sr-only">The model and how hard it thinks.</SheetDescription>
            </SheetHeader>
            {content}
          </SheetContent>
        </Sheet>
      </>
    )
  }
  return (
    <Popover open={open} onOpenChange={onOpenChange}>
      <PopoverTrigger asChild>{trigger}</PopoverTrigger>
      <PopoverContent align={align} aria-label="Model and thinking" className="flex w-[min(306px,calc(100vw-24px))] flex-col bg-floating p-0 shadow-float">
        {content}
      </PopoverContent>
    </Popover>
  )
}

export function ModelButton({ asRow = false, thread, model, ...props }: ModelButtonProps) {
  const [open, setOpen] = useState(false)
  const short = shortModel(model.name)
  const words = { 'aria-label': `Model: ${short}`, 'aria-description': 'Shows the models you can switch this chat to' }
  const menu = { ...props, thread, load: thread.loadModels && (() => thread.loadModels!()), open, onOpenChange: setOpen }
  if (!asRow) return <ModelMenu {...menu} phone={false} trigger={<ModelTrigger thread={thread} model={model} title="Model for this chat" {...words} className="-me-2 max-w-60" />} />
  return (
    <ModelMenu
      {...menu}
      phone
      trigger={
        <button
          type="button"
          onClick={() => setOpen(true)}
          aria-haspopup="dialog"
          {...words}
          className="flex min-h-11 w-full cursor-pointer items-center gap-3 px-3.5 py-2.5 text-start text-[14px] text-ink outline-none hover:bg-ink/8 focus-visible:bg-ink/8 focus-visible:ring-[3px] focus-visible:ring-ring/50 focus-visible:ring-inset"
        >
          <Cpu className="size-[17px] shrink-0 text-secondary-ink" strokeWidth={1.75} aria-hidden="true" />
          <ModelLabel thread={thread} model={model} />
          <span className="flex max-w-[60%] min-w-0 items-center gap-1.5 text-secondary-ink">
            <ChatModelIcon thread={thread} model={model} size={20} />
            <bdi className="truncate">{short}</bdi>
            <ChevronsUpDown className="size-3.5 shrink-0" aria-hidden="true" />
          </span>
        </button>
      }
    />
  )
}
