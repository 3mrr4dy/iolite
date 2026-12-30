/**
 * Picks a model for one Bot, its default or a backup, from the providers its profile can use. The
 * current provider comes first. Each provider keeps its own order, including during search.
 */
import { useId, useState } from 'react'
import { RadioGroup, RadioGroupItem } from '@/components/ui/radio-group'
import { matchesModel, sameNamed } from '@/features/composer/modelAuthors'
import { ProviderIcon } from '@/features/composer/modelMarks'
import { SheetForm, SheetSection } from '@/features/profile/SheetForm'
import { SearchField } from '@/features/settings/SearchField'
import { troubleWords } from '@/features/settings/modelWords'
import { modelName } from '@/model/chat/modelName'
import { type BotModel, type BotProvider, type ModelRoute, routeTrouble, sameRoute } from '@/model/profile/BotModel'

const shownAtMost = 40

export function ModelPicker({
  bot,
  agentName,
  use,
  problem,
  close,
  perform
}: {
  bot: BotModel
  agentName: string
  use: 'default' | 'backup'
  problem: string | null
  close: () => void
  perform: (route: ModelRoute) => void
}) {
  const id = useId()
  const [query, setQuery] = useState('')
  const [picked, setPicked] = useState<ModelRoute | null>(null)
  const taken = [...(bot.current ? [bot.current] : []), ...(use === 'backup' ? (bot.backups ?? []) : [])]
  const own = bot.current?.provider
  const providers = [...bot.providers].sort((a, b) => Number(b.slug === own) - Number(a.slug === own))
  const groups = providers.map((provider) => ({
    provider,
    models: provider.models.filter((model) => !taken.some((route) => sameRoute(route, { provider: provider.slug, model })) && matchesModel(query, provider, model))
  }))
  const other = picked && picked.provider !== own ? bot.providerName(picked.provider) : null
  // Slugs and model names hold any character but a line break.
  const keyOf = (route: ModelRoute) => `${route.provider}\n${route.model}`
  const pick = (key: string) => {
    const [provider, model] = key.split('\n') as [string, string]
    setPicked({ provider, model })
  }
  const row = (provider: BotProvider, model: string, showsId: boolean) => {
    const trouble = routeTrouble(provider, model)
    const label = `${id}-${provider.slug}-${provider.models.indexOf(model)}`
    return (
      <label key={model} htmlFor={label} className="flex min-h-8 cursor-pointer items-center gap-2.5 px-3 py-1 text-[13px] pointer-coarse:min-h-11 pointer-coarse:text-[15px] text-ink hover:bg-selection has-data-[state=checked]:bg-selection has-disabled:cursor-default has-disabled:opacity-60 motion-safe:transition-colors motion-safe:duration-100">
        {/* A backup that waits now may be fine by the time it's needed. */}
        <RadioGroupItem id={label} value={keyOf({ provider: provider.slug, model })} disabled={trouble?.kind === 'notOnPlan' || (trouble !== null && use === 'default')} />
        <span className="flex min-w-0 flex-1 flex-col">
          <bdi className="text-start [overflow-wrap:anywhere]">{modelName(model)}</bdi>
          {showsId && <bdi className="text-start text-[12.5px] text-secondary-ink [overflow-wrap:anywhere]">{model}</bdi>}
          {trouble && <span className="text-[12.5px] text-secondary-ink">{troubleWords(trouble)}</span>}
        </span>
      </label>
    )
  }
  return (
    <SheetForm
      wide
      title={use === 'backup' ? 'Add a Backup' : 'Choose a Model'}
      description={use === 'backup' ? `A model ${agentName} moves to when its own can’t reply` : `The model ${agentName}’s new chats start on`}
      cancel={close}
      busy={bot.isBusy ? 'Saving…' : null}
      action={{ title: use === 'backup' ? 'Add Backup' : 'Use for New Chats', enabled: picked !== null, perform: () => picked && perform(picked) }}
    >
      <SearchField label="Search models" value={query} onChange={setQuery} />
      {groups.every((group) => group.models.length === 0) && <p className="text-[13.5px] text-secondary-ink">{query.trim() ? `No models match “${query.trim()}”.` : 'No other model is signed in for this Bot.'}</p>}
      <RadioGroup value={picked ? keyOf(picked) : ''} onValueChange={pick} aria-label="Model" className="gap-5">
        {groups
          .filter((group) => group.models.length > 0)
          .map(({ provider, models }) => {
            const shown = models.slice(0, shownAtMost)
            const twins = sameNamed(models)
            return (
              <SheetSection
                key={provider.slug}
                title={
                  <span className="flex items-center gap-2">
                    <ProviderIcon slug={provider.slug} name={provider.name} />
                    <bdi className="text-[13.5px] text-ink">{provider.name}</bdi>
                    {provider.slug === own && <span className="font-normal">In use now</span>}
                  </span>
                }
                footer={models.length > shownAtMost ? `${models.length - shownAtMost} more. Search to find them.` : undefined}
              >
                <div className="flex flex-col overflow-hidden rounded-xl border border-border bg-surface py-1">
                  {shown.map((model) => row(provider, model, twins.has(model)))}
                </div>
              </SheetSection>
            )
          })}
      </RadioGroup>
      {/* Always here, so a screen reader hears it change with the pick. */}
      <div role="status" className="empty:hidden">
        {other && (
          <p className="rounded-xl bg-needs-you-fill px-3.5 py-3 text-[13.5px] leading-snug text-needs-you-ink">
            {use === 'backup'
              ? `When ${agentName}’s own model can’t reply, Hermes sends the chat to ${other} without asking: its messages, files and memories.`
              : `${other} will get what ${agentName}’s new chats send: messages, files and memories.`}
          </p>
        )}
      </div>
      {problem && (
        <p role="alert" className="text-[13px] text-danger">
          {problem}
        </p>
      )}
    </SheetForm>
  )
}
