/**
 * The model and thinking level picked for a session that hasn't started, one per profile. They're read
 * from the gateway's catalogue for that profile and go to the session once it's made, the way its own
 * header changes them, so a pricier model still asks first. Nothing here changes a profile's defaults.
 */
import { field, nonBlank, str } from '@/gateway/json'
import type { ChatThread } from '@/model/chat/ChatThread'
import { type ChatModel, type ChatModelProvider, levelsFor, type ModelSwitch, nearestLevel, parseChatModelProvider, type ReasoningLevel } from '@/model/chat/chatModel'
import { profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { Observable } from '@/model/observable'

/** What was picked for one start. Either half is `null` when it's left to the profile. */
export interface StartChoice {
  model: { name: string; provider: string } | null
  reasoning: ReasoningLevel | null
}

export class StartSettings extends Observable {
  /** A session's: its pick never becomes a profile's default. */
  readonly contactId = 'session:new'
  modelProviders: ChatModelProvider[] = []
  /** What the profile starts sessions on, as the gateway says. */
  private standard: ChatModel | null = null
  private choice: StartChoice = { model: null, reasoning: null }
  private reads = 0

  constructor(
    private readonly gateway: GatewayModel,
    readonly profile: string
  ) {
    super()
  }

  /** What the session will run on. `null` until the gateway has said. */
  get model(): ChatModel | null {
    const base = this.choice.model ?? this.standard
    if (!base) return null
    const own = this.choice.model ? undefined : this.standard?.reasoning
    return { name: base.name, provider: base.provider, reasoning: this.choice.reasoning ?? own }
  }

  get isPicked(): boolean {
    return this.choice.model !== null || this.choice.reasoning !== null
  }

  /** Reads the catalogue. What was read stays when the gateway can't answer. */
  async load() {
    if (this.gateway.isDemo) return this.loadDemo()
    const link = this.gateway.onlineLink
    if (!link) return
    const read = ++this.reads
    const result = await link.request('model.options', { profile: this.profile }, 20_000).catch(() => undefined)
    const providers = field(result, 'providers')
    if (read !== this.reads || this.gateway.onlineLink !== link || !Array.isArray(providers)) return
    this.modelProviders = providers.map(parseChatModelProvider).filter((item): item is ChatModelProvider => item !== null)
    const name = nonBlank(str(field(result, 'model')))
    this.standard = name === undefined ? null : { name, provider: str(field(result, 'provider')) ?? '' }
    this.changed()
  }

  /** The demo's Bots hold its made-up catalogue. */
  private loadDemo() {
    const threads = this.gateway.contacts.flatMap((contact) => {
      const thread = contact.kind === 'agent' ? this.gateway.existingThread(contact.id) : null
      return thread?.model && thread.modelProviders.length ? [{ thread, own: profileOf(contact) === this.profile }] : []
    })
    const from = (threads.find((item) => item.own) ?? threads[0])?.thread
    if (!from?.model) return
    this.modelProviders = from.modelProviders
    this.standard = { ...from.model }
    this.changed()
  }

  setModel(name: string, provider: string): Promise<ModelSwitch> {
    const isStandard = this.standard?.name === name && this.standard.provider === provider
    const from = this.modelProviders.find((item) => item.slug === provider)
    const levels = from ? levelsFor(from, name) : []
    const level = this.choice.reasoning
    this.choice = {
      model: isStandard ? null : { name, provider },
      // A level the new model doesn't take goes to the nearest one it does, as in an open session.
      reasoning: level && levels.length ? nearestLevel(level, levels) : null
    }
    this.changed()
    return Promise.resolve({ kind: 'switched' })
  }

  setReasoning(level: ReasoningLevel) {
    this.choice = { ...this.choice, reasoning: level }
    this.changed()
  }

  makeModelDefault(): Promise<ModelSwitch> {
    return Promise.resolve({ kind: 'failed', message: 'A session’s model can’t be made a default.' })
  }

  makeReasoningDefault() {}

  /** Back to the profile's own model and level. */
  reset() {
    if (!this.isPicked) return
    this.choice = { model: null, reasoning: null }
    this.changed()
  }

  /** Hands the pick to the session being started: the next one starts on the profile's own again. */
  take(): StartChoice {
    const taken = this.choice
    this.reset()
    return taken
  }

  /** @internal The demo's session shows what it was started on. */
  showOn(thread: ChatThread, choice: StartChoice) {
    const base = choice.model ?? this.standard
    if (!base) return
    thread.modelProviders = this.modelProviders
    thread.model = { name: base.name, provider: base.provider, reasoning: choice.reasoning ?? (choice.model ? undefined : this.standard?.reasoning) }
    thread.update()
  }
}

const settings = new WeakMap<GatewayModel, Map<string, StartSettings>>()

export function startSettings(gateway: GatewayModel, profile: string): StartSettings {
  const all = settings.get(gateway) ?? new Map<string, StartSettings>()
  settings.set(gateway, all)
  let current = all.get(profile)
  if (!current) all.set(profile, (current = new StartSettings(gateway, profile)))
  return current
}

/** Puts `choice` on a session just made. Answers why it couldn't, in words, or `null` when it's on it. */
export async function applyStartChoice(from: StartSettings, choice: StartChoice, thread: ChatThread, confirm: (message: string) => Promise<boolean>): Promise<string | null> {
  if (thread.isDemo) {
    from.showOn(thread, choice)
    return null
  }
  const { model, reasoning } = choice
  if (model && (thread.model?.name !== model.name || thread.model.provider !== model.provider)) {
    let result = await thread.setModel(model.name, model.provider)
    if (result.kind === 'needsConfirmation') {
      if (!(await confirm(result.message))) return `This session is still on ${thread.model?.name ?? 'the profile’s model'}.`
      result = await thread.setModel(model.name, model.provider, true)
    }
    if (result.kind === 'failed' || result.kind === 'needsConfirmation') return `Couldn’t switch to ${model.name}: ${result.message}`
  }
  if (reasoning && !(await thread.setReasoning(reasoning))) return 'The thinking level wasn’t set.'
  return null
}
