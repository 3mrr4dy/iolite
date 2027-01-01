/**
 * A turn's tools as what happened, for the Simple view: every step in order, in words (StoryList.tsx). It names the app, the file, the site, the program and what was
 * searched for, and says why and what stopped it. Whole paths and commands, typed text and what came
 * back stay in the Advanced view.
 */
import { nowDoing } from '@/features/thread/liveActivity'
import { macAction } from '@/features/thread/macActivity'
import { named, percentOf, toldSteps } from '@/features/thread/usedTools'
import { commandName } from '@/model/chat/commandName'
import { fileName, macDetails } from '@/model/chat/macAct'
import type { StepState, ToolStep } from '@/model/chat/transcriptItem'
import { sourceSite } from '@/model/chat/webSources'

export interface StoryStep {
  /** The first of its calls. */
  id: string
  /** What it did: "Read Helium’s window". */
  title: string
  /** Why, in the Bot's own words, in any language. */
  why: string | null
  /** What stopped it. */
  problem: string | null
  state: StepState
  /** It's known to have worked. History doesn't say. */
  sure: boolean
  /** The same thing done again, one after another. */
  count: number
  seconds: number | null
  progress: string | null
}

/** Running, done, and what was asked: "Couldn’t " goes before the last. */
type Words = readonly [doing: string, did: string, ask: string]

const after = ([doing, did, ask]: Words, rest: string): Words => [`${doing} ${rest}`, `${did} ${rest}`, `${ask} ${rest}`]
const reading: Words = ['Reading', 'Read', 'Read']
const opening: Words = ['Opening', 'Opened', 'Open']
const lowerFirst = (text: string) => text.replace(/^./, (first) => first.toLowerCase())
const upperFirst = (text: string) => text.replace(/^./, (first) => first.toUpperCase())

// MARK: - The Mac

/** "Helium" for `net.imput.helium`. */
function appFromBundle(bundle: string | undefined): string | undefined {
  const last = bundle?.split('.').pop()
  return last && /^[\w -]{2,40}$/.test(last) ? upperFirst(last) : undefined
}

/** The app a step is about, by the name another step called it when this one has only its ID. */
function appOf(step: ToolStep, all: readonly ToolStep[]): string | undefined {
  if (step[macDetails]?.app) return step[macDetails].app
  const derived = appFromBundle(step[macDetails]?.bundle)
  const plain = (name: string) => name.toLowerCase().replace(/[\s-]/g, '')
  return derived && (all.find(({ [macDetails]: mac }) => mac?.app && plain(mac.app).endsWith(plain(derived)))?.[macDetails]?.app ?? derived)
}

const inWindow: Record<string, Words> = {
  press: ['Pressing a button', 'Pressed a button', 'Press a button'],
  set_text: ['Typing', 'Typed', 'Type'],
  type: ['Typing', 'Typed', 'Type'],
  key: ['Pressing a key', 'Pressed a key', 'Press a key'],
  click: ['Clicking', 'Clicked', 'Click'],
  double_click: ['Double-clicking', 'Double-clicked', 'Double-click'],
  right_click: ['Opening a menu', 'Opened a menu', 'Open a menu'],
  move: ['Moving the pointer', 'Moved the pointer', 'Move the pointer'],
  drag: ['Dragging', 'Dragged', 'Drag'],
  scroll: ['Scrolling', 'Scrolled', 'Scroll']
}

function macWords(step: ToolStep, app: string | undefined): Words {
  const operation = step.operation ?? ''
  const { count = 0, file, program } = step[macDetails] ?? {}
  const here = app ?? 'an app'
  const its = app ? `${app}’s window` : 'a window'
  const within = (words: Words) => (app ? after(words, `in ${app}`) : words)
  switch (step.name) {
    case 'mac_app':
      if (operation === 'open') return after(opening, here)
      if (operation === 'activate') return [`Bringing ${here} forward`, `Brought ${here} forward`, `Bring ${here} forward`]
      if (operation === 'status') return after(['Checking', 'Checked', 'Check'], here)
      break
    case 'mac_window':
      if (operation === 'inspect' || operation === 'read_screen') return after(reading, its)
      if (operation === 'screenshot') return after(['Taking a picture of', 'Took a picture of', 'Take a picture of'], its)
      if (operation === 'press_sequence' || (operation === 'press' && count > 1)) return within(after(['Pressing', 'Pressed', 'Press'], count > 1 ? `${count} buttons` : 'buttons'))
      if (operation === 'fill_fields') return within(after(['Filling in', 'Filled in', 'Fill in'], count > 1 ? `${count} fields` : 'a form'))
      if (Object.hasOwn(inWindow, operation)) return within(inWindow[operation])
      break
    case 'mac_read':
      return after(reading, file ?? 'a file')
    case 'mac_write':
      return after(['Writing', 'Wrote', 'Write'], file ?? 'a file')
    case 'mac_list':
      return after(['Looking in', 'Looked in', 'Look in'], file ?? 'a folder')
    case 'mac_search':
      return ['Searching files', 'Searched files', 'Search files']
    case 'mac_share_image':
      return ['Sharing an image', 'Shared an image', 'Share an image']
    case 'mac_run':
      return after(['Running', 'Ran', 'Run'], program ?? 'a command')
    case 'request_mac_action':
      if (program) return after(['Running', 'Ran', 'Run'], program)
      break
  }
  const words = macAction(step.name)
  return words ? [words[0], words[1], words[2].replace('Couldn’t ', '').replace(/^./, (first) => first.toUpperCase())] : ['Working', 'Worked', 'Work']
}

/** What the Mac said, for someone who has never seen its codes. */
const problems: Record<string, string> = {
  foreground_required: 'The app had to be in front first',
  computer_use_off: 'Controlling this Mac is turned off',
  policy_denied: 'This Mac’s settings don’t allow it',
  declined: 'You didn’t allow it',
  expired: 'Nobody answered in time',
  cancelled: 'Cancelled',
  mac_offline: 'Your Mac was offline',
  mac_unavailable: 'Your Mac wasn’t available',
  mac_busy: 'Your Mac was busy with something else',
  window_unavailable: 'No window was open to work in',
  stale_reference: 'The window changed in the meantime',
  accessibility_required: 'It needs Accessibility permission on your Mac',
  screen_recording_required: 'It needs Screen Recording permission on your Mac',
  read_failed: 'It couldn’t be read',
  run_failed: 'It stopped partway',
  result_withheld: 'The result stayed on your Mac',
  command_unavailable: 'That command isn’t available',
  workspace_unavailable: 'The folder wasn’t available',
  invalid_request: 'The request wasn’t complete'
}

// MARK: - Everything else

const inBrowser: Record<string, Words> = {
  browser_navigate: after(opening, 'a page'),
  browser_snapshot: after(reading, 'the page'),
  browser_click: inWindow.click,
  browser_type: inWindow.type,
  browser_press: inWindow.key,
  browser_scroll: inWindow.scroll,
  browser_back: ['Going back', 'Went back', 'Go back'],
  browser_vision: ['Looking at the page', 'Looked at the page', 'Look at the page'],
  browser_screenshot: ['Taking a picture of the page', 'Took a picture of the page', 'Take a picture of the page'],
  browser_get_images: ['Looking for pictures', 'Looked for pictures', 'Look for pictures'],
  browser_console: ['Checking the page’s log', 'Checked the page’s log', 'Check the page’s log']
}

function wordsOf(step: ToolStep, app: string | undefined): Words {
  const { name } = step
  if (macAction(name)) return macWords(step, app)
  const file = fileName(step.context)
  const pages = step.sources ?? []
  switch (name) {
    case 'read_file':
      return after(reading, file ?? 'a file')
    case 'write_file':
    case 'patch': {
      // Without its result nobody knows that it came off (`usedTools.ts`).
      const did = step.duration === undefined ? 'Worked on' : name === 'patch' ? 'Edited' : 'Wrote'
      return after(name === 'patch' ? ['Editing', did, 'Edit'] : ['Writing', did, 'Write'], file ?? 'a file')
    }
    case 'terminal':
      return after(['Running', 'Ran', 'Run'], commandName(step.command ?? step.context) ?? 'a command')
    case 'web_search':
      return ['Searching the web', 'Searched the web', 'Search the web']
    case 'search_files':
      return ['Searching files', 'Searched files', 'Search files']
    case 'session_search':
      return ['Searching earlier chats', 'Searched earlier chats', 'Search earlier chats']
    case 'web_extract':
      return after(reading, pages.length > 1 ? `${pages.length} web pages` : pages[0] ? sourceSite(pages[0].url) : 'a web page')
    case 'browser_navigate':
      return after(opening, pages[0] ? sourceSite(pages[0].url) : 'a page')
    case 'skill_view': {
      const skill = /^[\w -]{2,48}$/.test(step.context) ? step.context : null
      return after(['Using', 'Used', 'Use'], skill ? `the ${skill} skill` : 'a skill')
    }
  }
  if (Object.hasOwn(inBrowser, name)) return inBrowser[name]
  const { words, service, action } = named(name)
  if (service && action) return [action, action, action]
  return [nowDoing(name), words[0], upperFirst(words[1].replace('Couldn’t ', ''))]
}

/** What a search was for. */
const searches = new Set(['web_search', 'x_search', 'search_files', 'session_search'])

/** "Searched the web for “hiking boots”". */
function sought(step: ToolStep): string {
  const line = step[macDetails]?.query ?? (searches.has(step.name) ? step.context.trim().split('\n')[0] : '')
  // A folder or an address in place of words isn't what it was for.
  return line && !line.includes('/') ? ` for “${line.length > 80 ? `${line.slice(0, 80).trimEnd()}…` : line}”` : ''
}

function problemOf(step: ToolStep): string | null {
  if (step.state !== 'failed') return null
  const code = step[macDetails]?.error
  if (code && Object.hasOwn(problems, code)) return problems[code]
  return step.exitCode ? `It ended with an error (${step.exitCode})` : null
}

function titleOf(step: ToolStep, [doing, did, ask]: Words): string {
  if (step.state === 'running') return doing
  // The command ran, and said itself that something was wrong.
  if (step.state === 'failed') return step.exitCode ? did : `Couldn’t ${lowerFirst(ask)}`
  return macAction(step.name) && !step[macDetails]?.settled && step.duration === undefined ? ask : did
}

// MARK: - Together

/** What a running step is doing: "Reading Helium’s window". */
export const storyDoing = (step: ToolStep, all: readonly ToolStep[]): string => wordsOf(step, appOf(step, all))[0]

/** Every step in order. The same one again, right after itself, is one with a count. */
export function workStory(steps: readonly ToolStep[]): StoryStep[] {
  const told = toldSteps(steps)
  const story: StoryStep[] = []
  let key = ''
  for (const step of told) {
    const words = wordsOf(step, appOf(step, told))
    const why = step[macDetails]?.reason ?? null
    const problem = problemOf(step)
    const title = titleOf(step, words) + sought(step)
    const seconds = step.duration ?? null
    const sure = step.state === 'done' && (seconds !== null || step[macDetails]?.settled === true)
    const now = { title, state: step.state, sure, progress: percentOf(step) }
    const next = [words[2], sought(step), why, step.state === 'failed', problem].join('\n')
    const same = next === key ? story.at(-1) : undefined
    if (same) Object.assign(same, now, { count: same.count + 1, seconds: seconds === null ? same.seconds : (same.seconds ?? 0) + seconds })
    else story.push({ id: step.id, why, problem, count: 1, seconds, ...now })
    key = next
  }
  return story
}

export interface StorySummary {
  title: string
  failed: boolean
}

/** The closed line: "Read notes.md" for one step, "8 steps" for more. */
export function storySummary(steps: readonly ToolStep[]): StorySummary {
  const story = workStory(steps)
  const title = story.length === 1 ? (story[0].count > 1 ? `${story[0].title} ${story[0].count} times` : story[0].title) : `${toldSteps(steps).length} steps`
  return { title, failed: story.some(({ state }) => state === 'failed') }
}
