/**
 * How hard the Bot thinks (`ThinkingControl` in UsualUI/Thread/ContextGauge.swift): a scale of the
 * levels its model takes, weakest first, one press each, with the level's name above it. The same in
 * the model panel and in a Bot's profile, however many levels there are.
 */
import { Pin } from 'lucide-react'
import { ToggleGroup } from 'radix-ui'
import { useId, useState } from 'react'
import { Button } from '@/components/ui/button'
import { fixedLevelWords, levelLabel, type Thinking, thinkingOf } from '@/features/composer/modelChoices'
import { ReasoningLine, ReasoningSlider } from '@/features/composer/ReasoningSlider'
import { cn } from '@/lib/utils'
import { defaultReasoning, type ChatModel, type ModelHolder, type ReasoningLevel } from '@/model/chat/chatModel'

/** The level in use, in words. */
export function thinkingWords(thread: ModelHolder, model: ChatModel, thinking: Exclude<Thinking, { kind: 'none' }>): string {
  if (thinking.kind === 'managed') return 'Managed by provider'
  if (thinking.kind === 'fixed') return fixedLevelWords(thread.modelProviders, model, thinking.level)
  return thinking.current ? levelLabel(thread.modelProviders, model, thinking.current) : 'Default'
}

/**
 * Nothing set leaves the scale empty, as the provider's own default isn't always reported. A saved
 * level the model doesn't take reads as the one Hermes sends instead. A model with one level, or
 * whose provider decides, says so with nothing to pick. `compact` is a slider (`ReasoningSlider`).
 */
export function ThinkingControl({ thread, model, agentName, compact = false, reset }: { thread: ModelHolder; model: ChatModel; agentName: string; compact?: boolean; reset?: () => void }) {
  const id = useId()
  /** The level under the pointer: its name shows before you pick it. */
  const [peeked, setPeeked] = useState<ReasoningLevel | null>(null)
  const thinking = thinkingOf(thread.modelProviders, model)
  if (thinking.kind === 'none') return null
  const label = (level: ReasoningLevel) => levelLabel(thread.modelProviders, model, level)
  const current = thinking.kind === 'choice' ? thinking.current : undefined
  const levels = thinking.kind === 'choice' ? thinking.levels : []
  const at = current ? levels.indexOf(current) : -1
  const peek = peeked && peeked !== current && levels.includes(peeked) ? peeked : null
  // A session's level is its own: it never becomes its profile's default.
  const pin = current && !thread.contactId?.startsWith('session:') && (
    <Button
      type="button"
      variant="ghost"
      size="icon-xs"
      className="text-secondary-ink"
      title={`Make this ${agentName}’s default thinking`}
      aria-label={`Make this ${agentName}’s default thinking`}
      onClick={() => void thread.makeReasoningDefault()}
    >
      <Pin className="size-3.5" aria-hidden="true" />
    </Button>
  )
  if (compact) {
    const words = thinkingWords(thread, model, thinking)
    if (thinking.kind !== 'choice') return <ReasoningLine words={words} />
    return (
      <ReasoningSlider
        // A level still being chosen belongs to the model it was chosen for.
        key={JSON.stringify([thread.contactId, model.provider, model.name, levels])}
        levels={levels}
        current={current}
        recommended={defaultReasoning(thread.modelProviders, model)}
        label={label}
        unset={words}
        pick={(level) => thread.setReasoning(level)}
        action={reset ? (
          <button
            type="button"
            onClick={reset}
            aria-label="Use profile default"
            title="Use profile default"
            className="-me-1 flex h-6 cursor-pointer items-center rounded-md px-1.5 text-secondary-ink outline-none hover:bg-ink/6 hover:text-ink focus-visible:ring-2 focus-visible:ring-ring pointer-coarse:h-10"
          >
            Reset
          </button>
        ) : pin}
      />
    )
  }
  return (
    <div className="flex w-full flex-col">
      <div className="flex min-h-6 items-center gap-2">
        <span id={id} className="flex-1">
          Thinking
        </span>
        <bdi className={current && !peek ? 'font-medium text-ink' : 'text-secondary-ink'}>{peek ? label(peek) : thinkingWords(thread, model, thinking)}</bdi>
        {pin}
      </div>
      {thinking.kind === 'choice' && (
        <>
          {/* The arrows only move between them: each pick is a call to the gateway. */}
          <ToggleGroup.Root
            type="single"
            value={current ?? ''}
            onValueChange={(value) => value && thread.setReasoning(value as ReasoningLevel)}
            aria-labelledby={id}
            onPointerLeave={() => setPeeked(null)}
            className="-mx-0.5 flex"
          >
            {levels.map((level, index) => (
              <ToggleGroup.Item
                key={level}
                value={level}
                title={label(level)}
                onPointerEnter={(event) => event.pointerType === 'mouse' && setPeeked(level)}
                onFocus={(event) => event.currentTarget.matches(':focus-visible') && setPeeked(level)}
                onBlur={() => setPeeked(null)}
                className="group/level flex h-7 min-w-0 flex-1 cursor-pointer items-center px-0.5 outline-none pointer-coarse:h-11"
              >
                <span
                  aria-hidden="true"
                  className={cn(
                    'h-2 w-full rounded-full group-focus-visible/level:ring-2 group-focus-visible/level:ring-ring group-focus-visible/level:ring-offset-2 group-focus-visible/level:ring-offset-floating motion-safe:transition-colors motion-safe:duration-150 forced-colors:border',
                    index === at ? 'bg-ink forced-colors:bg-[Highlight]' : index < at ? 'bg-ink/40 group-hover/level:bg-ink/55' : 'bg-ink/12 group-hover/level:bg-ink/25'
                  )}
                />
                <span className="sr-only">{label(level)}</span>
              </ToggleGroup.Item>
            ))}
          </ToggleGroup.Root>
          <div aria-hidden="true" className="flex justify-between gap-3 text-[11.5px] leading-4 text-secondary-ink">
            <bdi>{label(levels[0]!)}</bdi>
            <bdi>{label(levels.at(-1)!)}</bdi>
          </div>
        </>
      )}
    </div>
  )
}
