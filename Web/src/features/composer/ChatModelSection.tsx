/**
 * Port of `ChatModelSection` (UsualUI/Thread/ModelControls.swift), UsualUI/Thread/ContextGauge.swift
 * (`ContextGauge`, `PromptCacheLine`) and `PhoneChatSection`
 * (UsualUI/Profile/ProfilePhone.swift): the chat's model, how hard it thinks and how full its context
 * is, as the Bot profile's "This Chat" section. A model or level pick changes this chat only; Make
 * Default saves it as the Bot's own. Registers itself with the profile when this module loads.
 */
import { Brain, ChevronRight, ChevronsUpDown, Gauge, LoaderCircle, Pin, Snowflake, Wrench, Zap } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuRadioGroup, DropdownMenuRadioItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { fillingPercent, levelLabel, promptCacheWords, thinkingOf } from '@/features/composer/modelChoices'
import { ModelButton, ModelLabel, useModelPicking } from '@/features/composer/ModelPicker'
import { ThinkingControl, thinkingWords } from '@/features/composer/ThinkingControl'
import { ContextRing, contextRowValue, contextTitle, PlainContextGauge } from '@/features/profile/ContextPage'
import { registerProfileSection } from '@/features/profile/extensions'
import { useShell } from '@/features/shell/ShellContext'
import { showSessionTools } from '@/features/thread/SessionTools'
import { ProfileButton, ProfileRow, ProfileSection } from '@/features/profile/ProfileParts'
import { useChatPreferences } from '@/features/settings/chatPreferences'
import { cn } from '@/lib/utils'
import type { ChatThread } from '@/model/chat/ChatThread'
import { type ChatModel, type ChatUsage, isWarm, type PromptCache, type ReasoningLevel, tokens } from '@/model/chat/chatModel'
import type { Contact } from '@/model/contact'
import { useActiveGateway, useThread } from '@/model/react'

type Context = NonNullable<ChatUsage['context']>

function ChatModelSection({ contact, layout, open }: { contact: Contact; layout: 'panel' | 'page'; open?: (page: string) => void }) {
  const thread = useThread(contact.id)
  if (!thread?.model) return null
  return <Section thread={thread} model={thread.model} contact={contact} phone={layout === 'page'} open={open} />
}

function Section({ thread, model, contact, phone, open }: { thread: ChatThread; model: ChatModel; contact: Contact; phone: boolean; open?: (page: string) => void }) {
  const shell = useShell()
  const gateway = useActiveGateway()
  const picking = useModelPicking(thread)
  const context = thread.usage?.context ?? null
  const buttonProps = { thread, model, agentName: contact.name, agentDefault: contact.details, picking }
  return (
    <ProfileSection title="This Chat">
      {phone ? (
        <>
          <ModelButton {...buttonProps} asRow />
          <ThinkingMenu thread={thread} model={model} agentName={contact.name} />
          {thread.usage && context && <ContextRow context={context} open={() => open?.('context')} />}
        </>
      ) : (
        <>
          <ProfileRow>
            <ModelLabel thread={thread} model={model} />
            <ModelButton {...buttonProps} />
          </ProfileRow>
          {thinkingOf(thread.modelProviders, model).kind !== 'none' && (
            <ProfileRow>
              <ThinkingControl thread={thread} model={model} agentName={contact.name} />
            </ProfileRow>
          )}
          {thread.usage && context && (
            <ProfileRow>
              <ContextGauge thread={thread} usage={thread.usage} context={context} />
            </ProfileRow>
          )}
        </>
      )}
      {gateway && <ProfileButton icon={Wrench} onClick={() => showSessionTools(shell, gateway, contact.id)}>Tools and profile</ProfileButton>}
      {picking.alerts}
    </ProfileSection>
  )
}

/** The phone's Thinking row: a menu of the levels, with Make Default once one is set. A plain row when there's nothing to pick. */
function ThinkingMenu({ thread, model, agentName }: { thread: ChatThread; model: ChatModel; agentName: string }) {
  const thinking = thinkingOf(thread.modelProviders, model)
  if (thinking.kind === 'none') return null
  const shown = thinkingWords(thread, model, thinking)
  const row = 'flex min-h-11 w-full items-center gap-3 px-3.5 py-2.5 text-start text-[14px] text-ink'
  const name = (
    <>
      <Brain className="size-[17px] shrink-0 text-secondary-ink" strokeWidth={1.75} aria-hidden="true" />
      <span className="flex-1">Thinking</span>
    </>
  )
  if (thinking.kind !== 'choice') {
    return (
      <div className={row}>
        {name}
        <bdi className="text-secondary-ink">{shown}</bdi>
      </div>
    )
  }
  const { levels, current } = thinking
  return (
    <DropdownMenu>
      <DropdownMenuTrigger
        aria-label={`Thinking: ${shown}`}
        aria-description="How hard the Bot thinks in this chat"
        className={cn(row, 'cursor-pointer outline-none hover:bg-ink/8 focus-visible:bg-ink/8 focus-visible:ring-[3px] focus-visible:ring-ring/50 focus-visible:ring-inset')}
      >
        {name}
        <span className="flex items-center gap-1 text-secondary-ink">
          <bdi>{shown}</bdi>
          <ChevronsUpDown className="size-3.5" aria-hidden="true" />
        </span>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="bg-floating shadow-float">
        <DropdownMenuRadioGroup value={current ?? ''} onValueChange={(value) => value !== current && thread.setReasoning(value as ReasoningLevel)}>
          {levels.map((level) => (
            <DropdownMenuRadioItem key={level} value={level}>
              <bdi>{levelLabel(thread.modelProviders, model, level)}</bdi>
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
        {current && (
          <>
            <DropdownMenuSeparator />
            <DropdownMenuItem onSelect={() => void thread.makeReasoningDefault()}>
              <Pin aria-hidden="true" />
              Make Default for {agentName}
            </DropdownMenuItem>
          </>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

/** Hermes's own count rather than the provider's. */
const approx = (context: Context) => (context.estimated ? '~' : '')
const isFilling = (context: Context) => context.percent >= fillingPercent

/**
 * How full the chat's context is, always in view in the profile: a bar, the numbers, and Compress,
 * which turns prominent once the context is filling up. The Simple view's is Chat memory (ContextPage.tsx).
 */
export function ContextGauge({ thread, usage, context, compact = false }: { thread: ChatThread; usage: ChatUsage; context: Context; compact?: boolean }) {
  if (!useChatPreferences().advancedView) return <PlainContextGauge thread={thread} context={context} compact={compact} />
  const filling = isFilling(context)
  const totals = `${tokens(usage.input)} in, ${tokens(usage.output)} out, ${usage.calls === 1 ? '1 call' : `${usage.calls} calls`}`
  const details = usage.compressions > 0 ? `${totals} · compressed ${usage.compressions === 1 ? 'once' : `${usage.compressions} times`}` : totals
  return (
    <div className="flex w-full flex-col gap-1.5" role="group" aria-label="Context">
      <div className="flex items-baseline gap-2">
        <span className="flex-1">Context</span>
        <span className={cn('text-[13px] tabular-nums', filling ? 'text-needs-you-ink' : 'text-secondary-ink')}>
          {approx(context)}
          {tokens(context.used)} of {tokens(context.max)} · {approx(context)}
          {context.percent}%
        </span>
      </div>
      {/* Plain shapes, so the bar takes the amber once it's filling. */}
      <div role="meter" aria-label="Context" aria-valuemin={0} aria-valuemax={100} aria-valuenow={context.percent} aria-valuetext={`${context.percent} percent full`} className="h-1.5 overflow-hidden rounded-full bg-ink/10">
        <div
          className={cn('h-full rounded-full transition-[width] duration-300 ease-out', filling ? 'bg-needs-you-ink' : 'bg-ink/70', thread.isCompressing && 'opacity-50')}
          style={{ width: `${Math.min(Math.max(context.percent, 0), 100)}%` }}
        />
      </div>
      <div className="flex items-center gap-2 text-[12px] text-secondary-ink">
        {thread.isCompressing ? (
          <span className="flex flex-1 items-center gap-1.5" role="status">
            <LoaderCircle className="size-3 animate-spin" aria-hidden="true" />
            Compressing… summarizing older messages.
          </span>
        ) : (
          <>
            <span className="flex-1">{details}</span>
            <Button
              type="button"
              size="sm"
              variant={filling ? 'default' : 'outline'}
              disabled={!thread.canCompress}
              onClick={() => void thread.compress()}
              title="Summarize the older part of this chat so the Bot has room again"
              aria-description="Summarizes older messages so the Bot has room again"
              className={cn('h-7 rounded-full px-3 text-[12px]', filling && 'bg-needs-you-ink text-primary-foreground hover:bg-needs-you-ink/90')}
            >
              Compress
            </Button>
          </>
        )}
      </div>
      {thread.promptCache && <PromptCacheLine cache={thread.promptCache} />}
    </div>
  )
}

/** Whether the provider still has the chat cached, so the next message reads it cheaply, counting down to when it goes cold. */
export function PromptCacheLine({ cache }: { cache: PromptCache }) {
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 30_000)
    return () => clearInterval(timer)
  }, [])
  const Icon = isWarm(cache, now) ? Zap : Snowflake
  return (
    <p className="flex items-center gap-1.5 text-[12px] text-secondary-ink" title="While the prompt is cached, the next message costs less and starts sooner">
      <Icon className="size-3" aria-hidden="true" />
      {promptCacheWords(cache.warmUntil, now)}
    </p>
  )
}

/** The phone's Context row (Chat memory in Simple): how full, with a ring, opening its page in the profile. */
function ContextRow({ context, open }: { context: Context; open: () => void }) {
  const advanced = useChatPreferences().advancedView
  const filling = isFilling(context)
  const title = contextTitle(advanced)
  return (
    <>
      <button
        type="button"
        onClick={open}
        aria-label={title}
        aria-description={`${context.percent} percent full`}
        className="flex min-h-11 w-full cursor-pointer items-center gap-3 px-3.5 py-2.5 text-left text-[14px] text-ink outline-none hover:bg-ink/8 focus-visible:bg-ink/8"
      >
        <Gauge className="size-[17px] shrink-0 text-secondary-ink" strokeWidth={1.75} aria-hidden="true" />
        <span className="flex-1">{title}</span>
        <span className={filling ? 'text-needs-you-ink' : 'text-secondary-ink'}>{contextRowValue(context, advanced)}</span>
        <ContextRing percent={context.percent} filling={filling} />
        <ChevronRight className="size-3.5 shrink-0 text-secondary-ink" aria-hidden="true" />
      </button>
    </>
  )
}

registerProfileSection({ id: 'this-chat', inSettings: true, render: ({ contact, layout, open }) => <ChatModelSection contact={contact} layout={layout} open={open} /> })
