// @vitest-environment jsdom
/** Who makes and who serves a model, and the levels a chat's model is offered with. */
import { act, useReducer, useState } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { ThinkingControl } from '@/features/composer/ThinkingControl'
import { authorOf, matchesModel, sameNamed } from '@/features/composer/modelAuthors'
import { fixedLevelWords, levelLabel, thinkingOf } from '@/features/composer/modelChoices'
import { ModelMenu, ModelTrigger, useModelPicking } from '@/features/composer/ModelPicker'
import type { ChatThread } from '@/model/chat/ChatThread'
import { type ChatModel, type ChatModelProvider, type ModelHolder, type ModelSwitch, parseChatModelProvider, type ReasoningLevel } from '@/model/chat/chatModel'

vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)

const provider = (fields: Partial<ChatModelProvider> = {}): ChatModelProvider => ({ slug: 'opencode-go', name: 'OpenCode Go', models: [], limits: [], withoutReasoning: [], ...fields })
const go = provider({ models: ['glm-5.1', 'deepseek-v4', 'kimi-k2.5', 'gpt-5.1', 'claude-sonnet-5-5', 'house-blend'] })

describe('who made a model', () => {
  it.each([
    ['anthropic/claude-sonnet-5-5', 'Anthropic'],
    ['openai/gpt-oss-120b', 'OpenAI'],
    ['qwen3-coder', 'Qwen'],
    ['moonshotai/kimi-k2.5', 'Kimi'],
    ['o5-mini', 'OpenAI'],
    ['acme-labs/thing', 'Acme Labs'],
    ['accounts/fireworks/models/deepseek-v4', 'DeepSeek'],
    ['accounts/fireworks/models/thing', 'Other'],
    ['olympus', 'Other']
  ])('reads %s as %s', (model, name) => {
    expect(authorOf(go, model).name).toBe(name)
  })

  it('takes the gateway’s word over the name, with or without the provider’s folder', () => {
    const named = provider({ labNames: { 'house-blend': 'moonshotai', 'gpt-like': 'acme' } })
    expect(authorOf(named, 'opencode-go/house-blend').name).toBe('Kimi')
    expect(authorOf(named, 'gpt-like').name).toBe('Acme')
  })

  it('finds a model by its maker, in Arabic too, and by its provider', () => {
    const found = (query: string) => go.models.filter((model) => matchesModel(query, go, model))
    expect(found('anthropic')).toEqual(['claude-sonnet-5-5'])
    expect(found('كلود')).toEqual(['claude-sonnet-5-5'])
    expect(found('opencode kimi')).toEqual(['kimi-k2.5'])
  })

  it('tells apart two versions whose names read the same', () => {
    expect([...sameNamed(['claude-opus-4-1', 'claude-opus-4-1-20250805', 'gpt-5.1'])]).toEqual(['claude-opus-4-1', 'claude-opus-4-1-20250805'])
  })
})

const parsed = parseChatModelProvider({
  slug: 'go',
  name: 'Go',
  models: ['full', 'toggle', 'single', 'always', 'silent', 'never'],
  capabilities: {
    full: { reasoning_efforts: [{ id: 'low', label: 'Light' }, 'high', 'max'] },
    toggle: { can_disable_reasoning: true },
    single: { can_disable_reasoning: false, reasoning_efforts: ['high'] },
    silent: {},
    never: { reasoning: false }
  }
})!
const on = (name: string, reasoning?: 'low' | 'high') => ({ name, provider: 'go', reasoning })

describe('thinking', () => {
  it('offers only what the gateway names', () => {
    expect(thinkingOf([parsed], on('full', 'high'))).toEqual({ kind: 'choice', levels: ['none', 'low', 'high', 'max'], current: 'high' })
    expect(thinkingOf([parsed], on('toggle', 'high'))).toEqual({ kind: 'choice', levels: ['none', 'enabled'], current: 'enabled' })
    expect(thinkingOf([parsed], on('single'))).toEqual({ kind: 'fixed', level: 'high' })
    expect(thinkingOf([parsed], on('silent', 'high'))).toEqual({ kind: 'managed' })
    expect(thinkingOf([parsed], on('never'))).toEqual({ kind: 'none' })
    expect(thinkingOf([], on('full'))).toEqual({ kind: 'none' })
  })

  it('uses the provider’s word for a level, and ours without one', () => {
    expect(levelLabel([parsed], on('full'), 'low')).toBe('Light')
    expect(levelLabel([parsed], on('toggle'), 'enabled')).toBe('On')
    expect(fixedLevelWords([parsed], on('single'), 'high')).toBe('Always High')
    expect(fixedLevelWords([parsed], on('single'), 'enabled')).toBe('Always on')
  })
})

let page: HTMLElement
let root: Root
beforeEach(() => {
  page = document.body.appendChild(document.createElement('div'))
  root = createRoot(page)
})
afterEach(async () => {
  await act(async () => root.unmount())
  page.remove()
})
const radios = () => [...page.querySelectorAll<HTMLElement>('[role=radio]')]

describe('the thinking control', () => {
  const setReasoning = vi.fn()
  const show = (name: string, reasoning?: 'low' | 'high') =>
    act(async () => root.render(<ThinkingControl thread={{ modelProviders: [parsed], contactId: 'session:1', setReasoning } as unknown as ChatThread} model={on(name, reasoning)} agentName="Scout" />))

  it('picks a level with one press, and never unpicks the one in use', async () => {
    await show('full', 'low')
    expect(radios().map((item) => [item.textContent, item.getAttribute('aria-checked')])).toEqual([['Off', 'false'], ['Light', 'true'], ['High', 'false'], ['Max', 'false']])
    await act(async () => radios()[1]!.click())
    expect(setReasoning).not.toHaveBeenCalled()
    await act(async () => radios()[3]!.click())
    expect(setReasoning).toHaveBeenCalledExactlyOnceWith('max')
  })

  it('says what it can’t change, with nothing to press', async () => {
    await show('silent')
    expect(page.textContent).toBe('ThinkingManaged by provider')
    await show('single')
    expect(page.textContent).toBe('ThinkingAlways High')
    expect(radios()).toHaveLength(0)
  })
})

describe('the model panel', () => {
  const claude = parseChatModelProvider({ slug: 'anthropic', name: 'Anthropic', models: ['claude-opus-5-5', 'claude-haiku-5-5'], capabilities: { 'claude-opus-5-5': { reasoning_efforts: ['low', 'high', 'max'] }, 'claude-haiku-5-5': { reasoning: false } } })!
  const answers = vi.fn<(name: string, provider: string, confirmed?: boolean) => Promise<ModelSwitch>>()
  const makeDefault = vi.fn(async (): Promise<ModelSwitch> => ({ kind: 'switched' }))
  const setReasoning = vi.fn()
  let load: (() => Promise<unknown>) | undefined
  let providers: ChatModelProvider[]
  let draw: () => void
  let model: ChatModel

  function Harness({ contactId, phone }: { contactId: string; phone: boolean }) {
    const [, redraw] = useReducer((n: number) => n + 1, 0)
    draw = redraw
    const [open, setOpen] = useState(true)
    const thread: ModelHolder = {
      contactId, model, modelProviders: providers, setReasoning: (level: ReasoningLevel) => setReasoning(level), makeModelDefault: makeDefault, makeReasoningDefault: vi.fn(),
      setModel: async (name, provider, confirmed) => {
        const result = await answers(name, provider, confirmed)
        if (result.kind === 'switched') model = { name, provider }
        redraw()
        return result
      }
    }
    const picking = useModelPicking(thread)
    return (
      <>
        <ModelMenu thread={thread} agentName="Scout" agentDefault={{ model: 'claude-haiku-5-5', provider: 'anthropic' } as never} picking={picking} load={load} phone={phone} open={open} onOpenChange={setOpen}
          trigger={<ModelTrigger thread={thread} model={model} aria-label="Model" onClick={() => setOpen(true)} />} />
        {picking.alerts}
      </>
    )
  }
  const show = (contactId = 'session:1', phone = false) => act(async () => root.render(<Harness contactId={contactId} phone={phone} />))
  const get = (role: string) => document.querySelector<HTMLElement>(`[role=${role}]`)
  const options = () => [...document.querySelectorAll<HTMLElement>('[role=option]')]
  const option = (text: string) => options().find((item) => item.textContent!.includes(text))!
  const selected = () => options().filter((item) => item.getAttribute('aria-selected') === 'true').map((item) => item.textContent)
  const field = () => document.querySelector<HTMLInputElement>('[role=combobox]')!
  const marked = () => document.getElementById(field().getAttribute('aria-activedescendant')!)?.textContent
  const press = (text: string) => act(async () => [...document.querySelectorAll('button')].find((item) => item.textContent === text || item.getAttribute('aria-label') === text)!.click())
  const providerButton = () => document.querySelector<HTMLButtonElement>('button[aria-label^="Provider:"]')!
  const chooseProvider = async (name: string) => {
    await act(async () => void providerButton().dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })))
    const item = [...document.querySelectorAll<HTMLElement>('[role=menuitemradio]')].find((row) => row.getAttribute('aria-label') === name)
    await act(async () => item!.click())
  }
  const key = (name: string, more: KeyboardEventInit = {}) => act(async () => void field().dispatchEvent(new KeyboardEvent('keydown', { key: name, bubbles: true, cancelable: true, ...more })))
  const type = (text: string) => act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(field(), text)
    field().dispatchEvent(new Event('input', { bubbles: true }))
  })
  beforeEach(() => {
    vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} })
    vi.clearAllMocks()
    answers.mockResolvedValue({ kind: 'switched' })
    providers = [go, claude]
    model = { name: 'claude-opus-5-5', provider: 'anthropic', reasoning: 'high' }
    load = undefined
  })

  it('keeps a long catalogue in provider order without maker groups or headers', async () => {
    providers = [{ ...go, models: [...go.models, 'kimi-k2', 'gpt-5', 'glm-5'] }]
    model = { name: 'deepseek-v4', provider: 'opencode-go' }
    await show()
    expect(document.body.textContent).toContain('OpenCode Go')
    expect(document.body.textContent).toContain('9 models')
    expect(options()).toHaveLength(9)
    expect(options().map((item) => item.getAttribute('title'))).toEqual(providers[0]!.models)
    expect(get('listbox')?.textContent).not.toContain('OpenAI')
    expect(get('listbox')?.querySelectorAll('[role=group]')).toHaveLength(1)
    expect(get('listbox')?.querySelector('[role=group]')?.children).toHaveLength(9)
    await type('ديبسيك')
    expect(options()).toHaveLength(1)
    expect(document.body.textContent).not.toContain('9 models')
  })

  it('opens on the service in use, with its models, thinking and the search at hand', async () => {
    await show()
    expect([options().map((item) => item.textContent), selected(), marked()]).toEqual([['Claude Opus 5.5', 'Claude Haiku 5.5Default'], ['Claude Opus 5.5'], 'Claude Opus 5.5'])
    expect(document.activeElement).toBe(field())
    expect(providerButton().getAttribute('aria-label')).toBe('Provider: Anthropic')
    expect(get('menu')).toBeNull()
    const control = get('slider')!
    expect(control.getAttribute('aria-valuetext')).toBe('High')
    expect(control.getAttribute('aria-valuemax')).toBe('4')
    const move = (key: string) => act(async () => void control.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true })))
    await move('Home')
    expect(control.getAttribute('aria-valuetext')).toBe('Off')
    await move('End')
    expect(control.getAttribute('aria-valuetext')).toBe('Max')
    expect(setReasoning).not.toHaveBeenCalled()
    await move('Enter')
    expect(setReasoning).toHaveBeenCalledExactlyOnceWith('max')
    expect(document.querySelector('button[aria-label=Model]')!.textContent).toBe('Claude Opus 5.5High')
  })

  it('browses a provider without spending a switch and returns to the right catalogue after search', async () => {
    await show()
    await chooseProvider('OpenCode Go')
    expect(answers).not.toHaveBeenCalled()
    expect(providerButton().textContent).toBe('OpenCode Go')
    await type('كلود')
    expect(providerButton()).toBeNull()
    await act(async () => option('Haiku').click())
    await press('Clear search')
    expect(providerButton().textContent).toBe('Anthropic')
    expect(selected()).toEqual(['Claude Haiku 5.5Default'])
    expect(get('slider')).toBeNull()
    expect(document.activeElement).toBe(field())
  })

  it('allows successive arrow previews and cancels an uncommitted change when leaving the model', async () => {
    await show()
    const control = get('slider')!
    const move = (key: string) => act(async () => void control.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true })))
    vi.useFakeTimers()
    try {
      await move('ArrowLeft')
      await move('ArrowLeft')
      expect(control.getAttribute('aria-valuetext')).toBe('Off')
      await move('ArrowRight')
      expect(control.getAttribute('aria-valuetext')).toBe('Low')
      expect(setReasoning).not.toHaveBeenCalled()
      await act(async () => void vi.advanceTimersByTime(500))
      expect(setReasoning).toHaveBeenCalledExactlyOnceWith('low')
      await move('End')
      await act(async () => option('Haiku').click())
      await act(async () => void vi.advanceTimersByTime(500))
      expect(setReasoning).toHaveBeenCalledTimes(1)
      expect(get('slider')).toBeNull()
    } finally {
      vi.useRealTimers()
    }
  })

  it('previews a drag, cancels it without writing, and commits once on release', async () => {
    await show()
    const slider = get('slider')!
    slider.setPointerCapture = vi.fn()
    vi.spyOn(slider.firstElementChild!, 'getBoundingClientRect').mockReturnValue(new DOMRect(0, 10, 300, 3))
    const point = (event: string, x: number) => act(async () => void slider.dispatchEvent(new PointerEvent(event, { clientX: x, pointerId: 1, isPrimary: true, button: 0, bubbles: true })))
    await point('pointerdown', 200)
    await point('pointermove', 300)
    expect(slider.getAttribute('aria-valuetext')).toBe('Max')
    await point('pointercancel', 300)
    expect(slider.getAttribute('aria-valuetext')).toBe('High')
    await point('pointerdown', 200)
    await point('pointermove', 0)
    await point('pointermove', 100)
    expect(slider.getAttribute('aria-valuetext')).toBe('Low')
    expect(setReasoning).not.toHaveBeenCalled()
    await point('pointerup', 100)
    expect(setReasoning).toHaveBeenCalledExactlyOnceWith('low')
  })

  it('switches with one press and stays for the thinking, in the same order; the one in use closes it', async () => {
    await show()
    await chooseProvider('OpenCode Go')
    expect(options().map((item) => item.textContent)).toEqual(['GLM-5.1', 'DeepSeek V4', 'Kimi K2.5', 'GPT-5.1', 'Claude Sonnet 5.5', 'house-blend'])
    await act(async () => option('Kimi').click())
    expect(answers).toHaveBeenCalledExactlyOnceWith('kimi-k2.5', 'opencode-go', false)
    expect([selected(), options()[0]!.textContent, document.activeElement === field()]).toEqual([['Kimi K2.5'], 'GLM-5.1', true])
    await act(async () => option('Kimi').click())
    expect([get('listbox'), answers.mock.calls.length]).toEqual([null, 1])
  })

  it('goes by keyboard: arrows, services, and Return, but not one still held', async () => {
    await show()
    await key('Enter', { repeat: true })
    expect(get('listbox')).not.toBeNull()
    await key('ArrowDown')
    await key('ArrowDown')
    expect(marked()).toContain('Claude Haiku 5.5')
    await key('ArrowRight')
    expect(marked()).toBe('GLM-5.1')
    await key('ArrowDown')
    await key('Enter')
    expect(answers).toHaveBeenCalledExactlyOnceWith('deepseek-v4', 'opencode-go', false)
    await key('Enter')
    expect(get('listbox')).toBeNull()
  })

  it('searches every service, in Arabic too, and leaves an input method’s Return alone', async () => {
    await show()
    await type('كلود')
    expect(options().map((item) => item.textContent)).toEqual(['Claude Opus 5.5', 'Claude Haiku 5.5Default', 'Claude Sonnet 5.5'])
    expect([...document.querySelectorAll('[role=listbox] [role=group]')].map((item) => item.getAttribute('aria-label'))).toEqual(['Anthropic', 'OpenCode Go'])
    await key('Enter', { isComposing: true })
    expect(get('listbox')).not.toBeNull()
    await type('nothing like it')
    expect([options().length, get('status')?.textContent]).toEqual([0, 'No models match “nothing like it”.'])
    await key('Enter')
    expect(answers).not.toHaveBeenCalled()
  })

  it.each([true, false])('asks in place before a costlier model (yes: %s)', async (yes) => {
    answers.mockImplementation(async (_name, _provider, confirmed) => (confirmed ? { kind: 'switched' } : { kind: 'needsConfirmation', message: 'Kimi costs more.' }))
    await show()
    await chooseProvider('OpenCode Go')
    await act(async () => option('Kimi').click())
    expect(document.querySelectorAll('[role=alertdialog]')).toHaveLength(1)
    expect(get('alertdialog')!.textContent).toContain('Kimi costs more.')
    // A Return still held says no.
    expect(document.activeElement?.textContent).toBe('Keep Claude Opus 5.5')
    await press(yes ? 'Switch to Kimi K2.5' : 'Keep Claude Opus 5.5')
    expect([answers.mock.calls.map((call) => call[2]), model.name, get('alertdialog')]).toEqual([yes ? [false, true] : [false], yes ? 'kimi-k2.5' : 'claude-opus-5-5', null])
  })

  it('shows a switch on its way, takes no other meanwhile, and says why one failed', async () => {
    let finish!: (result: ModelSwitch) => void
    answers.mockReturnValue(new Promise((resolve) => { finish = resolve }))
    await show()
    await act(async () => option('Haiku').click())
    expect(option('Haiku').getAttribute('aria-busy')).toBe('true')
    await chooseProvider('OpenCode Go')
    await act(async () => option('Kimi').click())
    expect(answers).toHaveBeenCalledOnce()
    await act(async () => finish({ kind: 'failed', message: 'The gateway said no.' }))
    expect(get('alert')!.textContent).toContain('The gateway said no.')
    await press('Dismiss')
    expect(get('alert')).toBeNull()
  })

  it('still asks when the panel closed before the answer', async () => {
    let finish!: (result: ModelSwitch) => void
    answers.mockReturnValue(new Promise((resolve) => { finish = resolve }))
    await show()
    await act(async () => option('Haiku').click())
    await act(async () => void field().dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })))
    expect(get('listbox')).toBeNull()
    await act(async () => finish({ kind: 'needsConfirmation', message: 'It costs more.' }))
    expect(get('alertdialog')!.textContent).toContain('It costs more.')
  })

  it('shows the model in use while the others load, then says if they didn’t and tries again', async () => {
    let finish!: () => void
    load = vi.fn(() => new Promise<void>((resolve) => { finish = resolve }))
    providers = []
    await show()
    expect([selected(), get('status')?.textContent]).toEqual([['Claude Opus 5.5'], 'Loading models…'])
    await act(async () => finish())
    expect(get('status')?.textContent).toContain('didn’t load')
    await press('Try again')
    expect([load, get('status')?.textContent]).toEqual([expect.any(Function), 'Loading models…'])
    expect(load).toHaveBeenCalledTimes(2)
    await act(async () => {
      providers = [claude]
      finish()
      draw()
    })
    expect([options().length, get('status')]).toEqual([2, null])
  })

  it('makes a Bot’s model its default, never a session’s', async () => {
    await show('scout')
    await press('Make default for Scout')
    expect(makeDefault).toHaveBeenCalledExactlyOnceWith(false)
    await show('session:1')
    expect(document.body.textContent).not.toContain('Make default')
  })

  it('comes up as a sheet on a phone, with its keyboard down', async () => {
    await show('session:1', true)
    expect(get('dialog')!.textContent).toContain('Model')
    expect(document.activeElement).not.toBe(field())
    await act(async () => option('Haiku').click())
    expect([selected(), get('listbox') !== null]).toEqual([['Claude Haiku 5.5Default'], true])
  })
})
