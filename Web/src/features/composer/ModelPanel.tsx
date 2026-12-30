/**
 * What every model button opens (`ModelList` in UsualUI/Thread/ModelPicker.swift): search, who serves
 * the models, one service's models at a time, and how hard the one in use thinks, all in one place.
 * A pick applies at once and the panel stays, so its thinking can follow; picking it again closes it.
 * A costlier model's question and a refusal are answered here too, not in a dialog over it.
 */
import { BadgeCheck, Check, ChevronDown, LoaderCircle, Search, X } from 'lucide-react'
import { type KeyboardEvent, type ReactNode, useEffect, useId, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuLabel, DropdownMenuRadioGroup, DropdownMenuRadioItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { usesTouch } from '@/features/composer/keys'
import { authorOf, otherAuthor, sameNamed } from '@/features/composer/modelAuthors'
import { isBotDefault, type ModelGroup, modelGroups, shortModel, thinkingOf } from '@/features/composer/modelChoices'
import { AuthorIcon, ProviderIcon } from '@/features/composer/modelMarks'
import type { ModelPicking } from '@/features/composer/ModelPicker'
import { ThinkingControl } from '@/features/composer/ThinkingControl'
import { cn } from '@/lib/utils'
import type { ChatModelProvider, ModelHolder } from '@/model/chat/chatModel'
import type { AgentDetails } from '@/model/contact'

export interface ModelPanelProps {
  thread: ModelHolder
  agentName: string
  agentDefault: AgentDetails | undefined
  picking: ModelPicking
  dismiss: () => void
  phone: boolean
  /** Reads the catalogue, when it isn't here yet. */
  load?: () => Promise<unknown>
  /** Back to the profile's own model and thinking, once something else is picked. */
  reset?: (() => void) | null
  /** More about the chat, under its thinking. */
  children?: ReactNode
}

// Keep the makers’ marks and the active provider on the same visual baseline.
const serviceMark = 'border-0 bg-transparent text-inherit [&>svg]:size-[15px]'
const quietButton = 'shrink-0 cursor-pointer rounded-md px-1.5 py-1 text-ink outline-none hover:bg-ink/6 focus-visible:ring-2 focus-visible:ring-ring pointer-coarse:min-h-11'

/** `providers` with the model in use, though the catalogue leaves it out or hasn't come. */
function withCurrent(providers: readonly ChatModelProvider[], model: ModelHolder['model']): readonly ChatModelProvider[] {
  if (!model || providers.some((item) => item.slug === model.provider)) return providers
  return [{ slug: model.provider, name: model.provider || 'In use', models: [model.name], limits: [], withoutReasoning: [] }, ...providers]
}

export function ModelPanel({ thread, agentName, agentDefault, picking, dismiss, phone, load, reset, children }: ModelPanelProps) {
  const id = useId()
  const { model } = thread
  /** The model as the panel opened: a pick mustn't shuffle the list under the pointer. */
  const [first] = useState(model?.provider)
  const [query, setQuery] = useState('')
  const [service, setService] = useState<string>()
  /** The row Return picks. */
  const [marked, setMarked] = useState<string | null>(null)
  const search = useRef<HTMLInputElement>(null)
  const list = useRef<HTMLDivElement>(null)
  const { host } = picking
  useEffect(() => host(), [host])

  const isEmpty = thread.modelProviders.length === 0
  const [reads, setReads] = useState({ asked: 1, done: 0 })
  const latestLoad = useRef(load)
  useEffect(() => {
    latestLoad.current = load
  })
  useEffect(() => {
    if (!isEmpty || !latestLoad.current) return
    let gone = false
    void latestLoad.current().catch(() => undefined).then(() => !gone && setReads((now) => ({ ...now, done: reads.asked })))
    return () => {
      gone = true
    }
  }, [isEmpty, reads.asked])
  const isLoading = isEmpty && !!load && reads.done < reads.asked

  const searching = query.trim() !== ''
  const providers = withCurrent(thread.modelProviders, model)
  const all = modelGroups(providers, model ?? { name: '', provider: '' }, '')
  // Keep the entire provider menu still, including the services not in use.
  const order = [first, ...providers.map((item) => item.slug)]
  all.sort((a, b) => order.indexOf(a.provider.slug) - order.indexOf(b.provider.slug))
  const shown = all.find((group) => group.provider.slug === (service ?? model?.provider)) ?? all[0]
  const matches = searching ? modelGroups(providers, model ?? { name: '', provider: '' }, query) : []
  const groups = searching ? all.flatMap(({ provider }) => matches.find((group) => group.provider.slug === provider.slug) ?? []) : shown ? [shown] : []
  // Filtering keeps the provider's order. Keyboard navigation and the
  // rendered list share that same sequence, including when searching.
  const sections = groups.map(({ provider, models }) => ({ provider, models, twins: sameNamed(models) }))
  const keyOf = (provider: string, name: string) => JSON.stringify([provider, name])
  const rows = sections.flatMap(({ provider, models }) => models.map((name) => ({ key: keyOf(provider.slug, name), name, provider: provider.slug })))
  const currentKey = model ? keyOf(model.provider, model.name) : null
  const fallback = !searching && rows.some((row) => row.key === currentKey) ? currentKey : rows[0]?.key
  const active = rows.find((row) => row.key === marked) ?? rows.find((row) => row.key === fallback)
  const indexes = new Map(rows.map((row, index) => [row.key, index]))
  const rowId = (key: string) => `${id}-${indexes.get(key)}`

  // The one Return would pick stays in view, from the model in use as the panel opens.
  const activeKey = active?.key
  useEffect(() => {
    list.current?.querySelector('[data-active]')?.scrollIntoView?.({ block: 'nearest' })
  }, [activeKey])

  // A session's pick is its own: it never becomes its profile's default.
  const ownOnly = thread.contactId?.startsWith('session:') === true
  const { pending, question, problem } = picking
  const pick = (name: string, provider: string) => {
    if (pending) return
    setMarked(keyOf(provider, name))
    if (name === model?.name && provider === model.provider) return dismiss()
    // A cross-provider result becomes the return destination when the search clears.
    if (searching) setService(undefined)
    void picking.switchTo(name, provider)
  }
  const show = (slug: string) => {
    setQuery('')
    setMarked(null)
    setService(slug)
  }
  const backToSearch = () => {
    if (!usesTouch()) search.current?.focus()
  }

  const onKeyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.nativeEvent.isComposing) return
    const step = (items: readonly unknown[], at: number, by: number) => Math.min(Math.max(at + by, 0), items.length - 1)
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault()
      const next = rows[step(rows, active ? rows.indexOf(active) : -1, event.key === 'ArrowDown' ? 1 : -1)]
      if (next) setMarked(next.key)
    } else if (event.key === 'Enter') {
      event.preventDefault()
      // Still held from opening the panel, it would only close it again.
      if (!event.repeat && active) pick(active.name, active.provider)
    } else if ((event.key === 'ArrowLeft' || event.key === 'ArrowRight') && query === '' && shown) {
      event.preventDefault()
      const forward = (event.key === 'ArrowRight') === (getComputedStyle(event.currentTarget.parentElement!).direction !== 'rtl')
      show(all[step(all, all.indexOf(shown), forward ? 1 : -1)]!.provider.slug)
    }
  }

  const row = (provider: ChatModelProvider, name: string, showsId: boolean) => {
    const key = keyOf(provider.slug, name)
    const selected = key === currentKey
    const isPending = pending?.model === name && pending.provider === provider.slug
    const isActive = key === active?.key
    const author = authorOf(provider, name)
    return (
      <div
        key={key}
        id={rowId(key)}
        role="option"
        aria-selected={selected}
        aria-busy={isPending || undefined}
        aria-disabled={(!!pending && !isPending) || undefined}
        data-active={isActive ? '' : undefined}
        title={name}
        // The search keeps the focus, so typing and the arrows go on working.
        onMouseDown={(event) => event.preventDefault()}
        onPointerMove={(event) => event.pointerType === 'mouse' && !isActive && setMarked(key)}
        onClick={() => pick(name, provider.slug)}
        className={cn(
          'flex min-h-8 cursor-pointer items-center gap-2.5 rounded-(--float-row-radius) px-2 py-1 text-start text-[13px] leading-[18px] text-ink select-none pointer-coarse:min-h-11 pointer-coarse:text-[15px]',
          isActive && 'bg-ink/6 pointer-coarse:bg-transparent',
          'active:bg-ink/8 pointer-coarse:active:bg-ink/8',
          selected && 'font-medium'
        )}
      >
        {/* A maker nobody named has no mark, so who serves it stands in. */}
        {author.id === otherAuthor.id ? <ProviderIcon slug={provider.slug} name={provider.name} size={17} className={serviceMark} /> : <AuthorIcon author={author} size={17} className={serviceMark} />}
        <span className="flex min-w-0 flex-1 flex-col">
          <bdi className="truncate text-start">{shortModel(name)}</bdi>
          {showsId && <bdi className="truncate text-start text-[11.5px] leading-4 font-normal text-secondary-ink">{name}</bdi>}
        </span>
        {isBotDefault(agentDefault, name, provider.slug) && <span className="shrink-0 text-[12px] font-normal text-secondary-ink">Default</span>}
        {isPending ? <LoaderCircle className="size-4 shrink-0 animate-spin text-secondary-ink" aria-label="Switching" /> : <Check className={cn('size-[15px] shrink-0', !selected && 'invisible')} aria-hidden="true" />}
      </div>
    )
  }

  // A touch is followed by a click at the same screen position. In a bottom
  // sheet, adding a Reset row *below* the slider would put it under that click.
  const thinking = model && thinkingOf(thread.modelProviders, model)
  const canAdjust = thinking?.kind === 'choice'
  const resetPick = () => { reset?.(); setService(undefined); setQuery(''); setMarked(null); backToSearch() }
  const asked = question && shortModel(question.model)
  return (
    <div className="flex min-h-0 flex-1 flex-col text-[13px] text-ink">
      <div className="flex min-h-11 shrink-0 items-center gap-2 border-b border-border/75 px-1.5 pointer-coarse:min-h-13">
        <label className="flex min-w-0 flex-1 items-center gap-2 self-stretch ps-2">
          <Search className="size-4 shrink-0 text-secondary-ink" aria-hidden="true" />
          <input
            ref={search}
            value={query}
            onChange={(event) => {
              setQuery(event.target.value)
              setMarked(null)
            }}
            onKeyDown={onKeyDown}
            role="combobox"
            aria-expanded="true"
            aria-controls={`${id}-models`}
            aria-autocomplete="list"
            aria-activedescendant={active ? rowId(active.key) : undefined}
            aria-label="Search models"
            placeholder="Search models"
            autoComplete="off"
            autoCorrect="off"
            spellCheck={false}
            dir="auto"
            autoFocus={!phone && !usesTouch()}
            className="min-w-0 flex-1 bg-transparent outline-none placeholder:text-secondary-ink pointer-coarse:text-[16px]"
          />
        </label>
        {query ? (
          <button
            type="button"
            aria-label="Clear search"
            onMouseDown={(event) => event.preventDefault()}
            onClick={() => { setQuery(''); setMarked(null); search.current?.focus() }}
            className="grid size-7 shrink-0 cursor-pointer place-items-center rounded-full text-secondary-ink outline-none hover:bg-ink/6 hover:text-ink focus-visible:ring-2 focus-visible:ring-ring pointer-coarse:size-11"
          >
            <X className="size-4" aria-hidden="true" />
          </button>
        ) : shown && !isEmpty && (
          <ProviderChoice groups={all} current={shown} choose={show} returnToSearch={backToSearch} phone={phone} />
        )}
      </div>
      <div ref={list} id={`${id}-models`} role="listbox" aria-label="Models" aria-busy={isLoading} className={cn('thin-scroll min-h-11 shrink overflow-y-auto overscroll-contain p-1.5', rows.length === 0 && 'hidden', phone ? 'max-h-[min(42dvh,288px)]' : 'max-h-[204px]')}>
        {sections.map(({ provider, models, twins }) => (
          <div key={provider.slug} role="group" aria-label={provider.name} className="not-first:mt-2">
            {searching && (
              <div aria-hidden="true" className="flex items-center gap-1.5 px-2.5 pt-1 pb-1.5 text-[12px] text-secondary-ink">
                <ProviderIcon slug={provider.slug} name={provider.name} size={16} className={serviceMark} />
                <bdi className="truncate">{provider.name}</bdi>
              </div>
            )}
            {models.map((name) => row(provider, name, twins.has(name)))}
          </div>
        ))}
      </div>
      {searching && rows.length === 0 && (
        <p role="status" className="flex min-h-16 shrink-0 items-center justify-center px-3 text-center text-secondary-ink wrap-anywhere">
          <span>No models match “<bdi>{query.trim()}</bdi>”.</span>
        </p>
      )}
      {isEmpty && (
        <div role="status" className="flex shrink-0 items-center gap-2 px-4 pb-2 text-[12.5px] text-secondary-ink">
          {isLoading ? (
            <><LoaderCircle className="size-3.5 animate-spin" aria-hidden="true" />Loading models…</>
          ) : (
            <>
              <span className="flex-1">The gateway’s models didn’t load.</span>
              {load && <button type="button" onClick={() => setReads((now) => ({ ...now, asked: now.asked + 1 }))} className={quietButton}>Try again</button>}
            </>
          )}
        </div>
      )}
      {question ? (
        <div role="alertdialog" aria-label={question.asDefault ? `Make ${asked} the default?` : `Switch to ${asked}?`} aria-describedby={`${id}-question`} className="flex shrink-0 flex-col gap-2 border-t border-border p-3">
          <p id={`${id}-question`} dir="auto" className="leading-5 wrap-anywhere">{question.message}</p>
          <div className="flex flex-wrap justify-end gap-2">
            {/* Focused, so a Return still held from the pick never agrees to a cost. */}
            <Button type="button" size="sm" variant="ghost" autoFocus className="max-w-full rounded-full pointer-coarse:h-11" onClick={() => { picking.answer(false); backToSearch() }}>
              <span className="truncate">{question.asDefault || !model ? 'Cancel' : `Keep ${shortModel(model.name)}`}</span>
            </Button>
            <Button type="button" size="sm" className="max-w-full rounded-full pointer-coarse:h-11" onClick={() => { picking.answer(true); backToSearch() }}>
              <span className="truncate">{question.asDefault ? 'Make default' : `Switch to ${asked}`}</span>
            </Button>
          </div>
        </div>
      ) : (
        <div className="flex shrink-0 flex-col gap-1 border-t border-border/75 px-3.5 py-2 empty:hidden">
          {problem && (
            <div role="alert" className="flex items-start gap-2">
              <p dir="auto" className="min-w-0 flex-1 py-1 leading-5 text-danger wrap-anywhere">{problem}</p>
              <button type="button" onClick={() => { picking.dismissProblem(); backToSearch() }} className={quietButton}>Dismiss</button>
            </div>
          )}
          {model && thinking?.kind !== 'none' && (
            <ThinkingControl compact thread={thread} model={model} agentName={agentName} reset={reset && canAdjust ? resetPick : undefined} />
          )}
          {children}
          {(!ownOnly || (reset && !canAdjust)) && <div className="flex min-h-5 items-center gap-2 text-[12px] leading-4 text-secondary-ink">
            <span className="flex-1">For this {ownOnly ? 'session' : 'chat'} only</span>
            {reset && !canAdjust && <button type="button" onClick={resetPick} className={quietButton}>Use profile default</button>}
            {model && !ownOnly && (isBotDefault(agentDefault, model.name, model.provider) ? (
              <span className="flex min-w-0 items-center gap-1">
                <BadgeCheck className="size-3.5 shrink-0" aria-hidden="true" />
                <bdi className="truncate">{agentName}’s default</bdi>
              </span>
            ) : (
              <button type="button" disabled={!!pending} onClick={() => void picking.makeDefault()} title={`Use ${shortModel(model.name)} in ${agentName}’s other chats, routines and rooms too`} className={cn(quietButton, 'max-w-[65%] truncate disabled:cursor-default disabled:opacity-50')}>
                Make default for <bdi>{agentName}</bdi>
              </button>
            ))}
          </div>}
        </div>
      )}
      {ownOnly && (!reset || canAdjust) && <span className="sr-only">For this session only</span>}
    </div>
  )
}

/** The header stays one line even for a gateway with dozens of providers. Switching
 * here only browses its catalogue. The active model changes on a model pick. */
function ProviderChoice({ groups, current, choose, returnToSearch, phone }: {
  phone: boolean
  groups: ModelGroup[]
  current: ModelGroup
  choose: (slug: string) => void
  returnToSearch: () => void
}) {
  const { provider, models } = current
  const trigger = useRef<HTMLButtonElement>(null)
  const [placement, setPlacement] = useState<{ side: 'left' | 'right' | 'bottom'; offset: number } | null>(null)
  const openMenu = (open: boolean) => {
    if (!open) return setPlacement(null)
    const button = trigger.current
    const surface = button?.closest<HTMLElement>('[role=dialog]')
    // The button is inset, especially when the menu flips to its left. Clear
    // the whole panel so the first model names never sit behind the submenu.
    const space = 224 + 16 // w-56, an 8px gutter and the window margin
    if (!phone && button && surface) {
      const panel = surface.getBoundingClientRect()
      const anchor = button.getBoundingClientRect()
      // Keyboard and accessibility activation can arrive during the opening scale animation.
      const layoutScale = panel.width > 0 ? surface.offsetWidth / panel.width : 1
      if (window.innerWidth - panel.right >= space) return setPlacement({ side: 'right', offset: (panel.right - anchor.right) * layoutScale + 8 })
      if (panel.left >= space) return setPlacement({ side: 'left', offset: (anchor.left - panel.left) * layoutScale + 8 })
    }
    setPlacement({ side: 'bottom', offset: 4 })
  }
  const brand = (item: ChatModelProvider) => (
    <>
      <ProviderIcon slug={item.slug} name={item.name} size={16} className={serviceMark} />
      <bdi className="min-w-0 truncate">{item.name}</bdi>
    </>
  )
  if (groups.length === 1) {
    return (
      <span title={provider.name} className="flex max-w-[50%] items-center gap-1.5 pe-2 text-[12px] font-medium text-secondary-ink">
        {brand(provider)}
        <span className="sr-only">{models.length} {models.length === 1 ? 'model' : 'models'}</span>
      </span>
    )
  }
  return (
    <DropdownMenu modal={false} open={placement !== null} onOpenChange={openMenu}>
      <DropdownMenuTrigger
        ref={trigger}
        // VoiceOver can activate a button without sending pointerdown.
        onClick={(event) => { if (event.detail === 0 && !placement) openMenu(true) }}
        aria-label={`Provider: ${provider.name}`}
        title={`Browse models from ${provider.name} or switch provider`}
        className="group/provider flex h-7 max-w-[52%] shrink-0 cursor-pointer items-center gap-1.5 rounded-full bg-ink/5 ps-2.5 pe-2 text-[12px] font-medium text-ink outline-none hover:bg-ink/9 focus-visible:ring-2 focus-visible:ring-ring data-[state=open]:bg-ink/10 motion-safe:transition-colors pointer-coarse:h-11 pointer-coarse:text-[13px]"
      >
        {brand(provider)}
        <ChevronDown aria-hidden="true" className="size-3.5 shrink-0 text-secondary-ink motion-safe:transition-transform motion-safe:duration-150 group-data-[state=open]/provider:rotate-180" />
      </DropdownMenuTrigger>
      <DropdownMenuContent
        side={placement?.side}
        align={placement?.side === 'bottom' ? 'end' : 'start'}
        sideOffset={placement?.offset}
        className="w-56 bg-floating shadow-float"
        onCloseAutoFocus={(event) => {
          if (!usesTouch()) {
            event.preventDefault()
            returnToSearch()
          }
        }}
      >
        <DropdownMenuLabel className="pt-1 text-xs text-secondary-ink">Providers</DropdownMenuLabel>
        <DropdownMenuRadioGroup value={provider.slug} onValueChange={choose}>
          {groups.map(({ provider: item, models: items }) => (
            <DropdownMenuRadioItem
              key={item.slug}
              value={item.slug}
              textValue={item.name}
              aria-label={item.name}
              title={item.name}
              className="cursor-pointer gap-2 ps-2 pe-8 text-[13px] data-[state=checked]:font-medium [&>span:first-child]:start-auto [&>span:first-child]:end-2"
            >
              {brand(item)}
              <span className="ms-auto text-[11.5px] font-normal text-secondary-ink tabular-nums">{items.length}</span>
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
