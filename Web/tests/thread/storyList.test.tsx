// @vitest-environment jsdom
/** The Simple view's list of steps (StoryList.tsx) and the panel that holds it (WorkPanel.tsx). */
import { act, type ReactNode } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { StoryList } from '@/features/thread/StoryList'
import { WorkPanel } from '@/features/thread/WorkPanel'
import { macDetails } from '@/model/chat/macAct'
import type { ToolStep } from '@/model/chat/transcriptItem'

vi.hoisted(() => {
  window.matchMedia = (() => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined })) as never
})

const step = (id: string, more: Partial<ToolStep> = {}): ToolStep => ({ id, name: 'read_file', context: `file${id}.md`, state: 'done', ...more })
const because = (id: string, reason: string, more: Partial<ToolStep> = {}) =>
  step(id, { name: 'mac_window', operation: 'inspect', [macDetails]: { operation: 'inspect', app: 'Helium', reason, settled: true }, ...more } as Partial<ToolStep>)
const many = (count: number) => Array.from({ length: count }, (_, at) => step(String(at)))

let root: Root
let page: HTMLElement
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  page = document.body.appendChild(document.createElement('div'))
  root = createRoot(page)
})
afterEach(() => {
  act(() => root.unmount())
  page.remove()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})
const show = (what: ReactNode) => act(() => root.render(what))
const rows = () => [...page.querySelectorAll<HTMLElement>('ol .story-row')]
const says = () => rows().map((row) => row.querySelector('.story-says')!.textContent)
const click = (element: Element | null) => act(() => (element as HTMLElement).click())

describe('a step', () => {
  it('can be pressed only when it has more to say', () => {
    show(<StoryList steps={[step('a', { duration: 4 }), because('b', 'Check the page')]} />)
    expect(rows().map(({ tagName }) => tagName)).toEqual(['DIV', 'BUTTON'])
    expect(rows()[0].querySelector('.story-time')?.textContent).toBe('4s')
    expect(rows()[1].textContent).toBe('Check the page')
    click(rows()[1])
    expect(rows()[1].textContent).toContain('Read Helium’s window')
    click(rows()[1])
    expect(rows()[1].textContent).toBe('Check the page')
  })

  it('opens when its words are cut off, and closes again', () => {
    vi.spyOn(Element.prototype, 'scrollHeight', 'get').mockReturnValue(66)
    vi.spyOn(Element.prototype, 'clientHeight', 'get').mockReturnValue(44)
    show(<StoryList steps={[step('a')]} />)
    expect(rows()[0].getAttribute('aria-expanded')).toBe('false')
    click(rows()[0])
    expect(rows()[0].querySelector('.line-clamp-2')).toBeNull()
    click(rows()[0])
    expect(rows()[0].querySelector('.line-clamp-2')).not.toBeNull()
  })

  it('says that it didn’t work without being pressed, even with only the Bot’s reason', () => {
    show(<StoryList steps={[because('a', 'Check the page', { state: 'failed' })]} />)
    expect(rows()[0].tagName).toBe('DIV')
    expect(rows()[0].querySelector('.story-problem')?.textContent).toBe('Couldn’t read Helium’s window')
  })

  it('shows how far the running one has got', () => {
    show(<StoryList steps={[step('a', { state: 'running', progress: '40%', duration: 9 })]} />)
    expect([...rows()[0].querySelectorAll('.story-time')].map((time) => time.textContent)).toEqual(['40%'])
  })
})

describe('direction', () => {
  const list = () => page.querySelector('.story-list')!
  it('is one for the list: the first reason’s, or what you asked until there is one', () => {
    show(<StoryList steps={[step('a')]} asked="افتح الملف وراجعه" />)
    expect(list().getAttribute('dir')).toBe('rtl')
    show(<StoryList steps={[step('a'), because('b', 'Check the page')]} asked="افتح الملف وراجعه" />)
    expect(list().getAttribute('dir')).toBe('ltr')
    show(<StoryList steps={[step('a'), because('b', 'أراجع الصفحة')]} />)
    expect(list().getAttribute('dir')).toBe('rtl')
  })

  it('keeps a title in order around an Arabic file name, and a reason in its own', () => {
    show(<StoryList steps={[step('a', { context: 'تقرير المبيعات النهائي.pdf' }), because('b', 'أراجع الصفحة')]} />)
    expect(rows().map((row) => row.querySelector('.story-says')!.getAttribute('dir'))).toEqual(['ltr', 'rtl'])
  })
})

describe('a long list', () => {
  const earlier = () => page.querySelector('.story-earlier')
  it('opens at its newest steps, and shows and hides the earlier ones', () => {
    show(<StoryList steps={[step('0', { state: 'failed' }), ...many(12).slice(1)]} />)
    expect(says()).toHaveLength(6)
    expect(earlier()?.textContent).toBe('6 earlier steps')
    expect(earlier()?.querySelector('[aria-label="Something didn’t work"]')).not.toBeNull()
    click(earlier())
    expect(says()).toHaveLength(12)
    expect(earlier()?.querySelector('.story-mark')).toBeNull()
    click(earlier())
    expect(says()).toHaveLength(6)
  })

  it('never takes a step away as new ones come', () => {
    show(<StoryList steps={many(8)} />)
    show(<StoryList steps={many(11)} />)
    expect(says()).toHaveLength(11)
    expect(earlier()).toBeNull()
  })

  it('keeps its place when it was long already', () => {
    show(<StoryList steps={many(12)} />)
    const [first] = says()
    show(<StoryList steps={many(15)} />)
    expect(says()[0]).toBe(first)
    expect(says()).toHaveLength(9)
  })
})

describe('the panel', () => {
  const panel = (running: boolean, seconds: number | null) => <WorkPanel turn={{ key: 'a', asked: 'راجع الملف', steps: [step('a')], running, seconds }} onClose={() => undefined} />
  it('says the whole time beside what you asked, once it’s done', () => {
    show(panel(true, 12))
    expect(page.querySelector('.work-panel-time')).toBeNull()
    show(panel(false, 134))
    expect(page.querySelector('header .work-panel-time')?.textContent).toBe('2m 14s')
    expect(page.querySelector('.story-list')?.getAttribute('dir')).toBe('rtl')
  })
})
