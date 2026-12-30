/**
 * The tools behind a finished turn, for the Simple view: friendly names and how often each was used.
 * It reads a step's name and state, and which of a fixed list of things a Mac app call did. Anything
 * else a tool was given and what came of it can hold paths, commands and secrets, so those stay in
 * the Advanced view.
 */
import { macAction, macOperationWords } from '@/features/thread/macActivity'
import { isMacAppTool } from '@/model/chat/macOperation'
import type { ToolStep } from '@/model/chat/transcriptItem'

interface Calls {
  count: number
  failed: number
  /** Still at work, of `count`. */
  active: number
  /** How long the finished ones took together, when Hermes says. */
  seconds: number | null
}

/** One thing a service, the browser or an app on the Mac was asked to do: "Search site catalog". */
export interface ServiceAction extends Calls {
  /** The first of its calls. */
  id: string
  label: string
}

export interface UsedTool extends Calls {
  /** The first of its calls, which names its row as its words change. */
  id: string
  /** What it did, as a line of its own: "Searched the web", or "Couldn’t search the web" when no call worked. */
  label: string
  /** The first of its calls by Hermes's name, for the icon. Never shown. */
  tool: string
  /** The service whose tools these are, with what it was asked to do: all of a server's tools are one. */
  service: string | null
  actions: ServiceAction[]
  /** Hermes's name for the newest call still running, for what it says meanwhile (`nowDoing`), and how far that is when it says so as a percentage. */
  running: string | null
  progress: string | null
}

/** What a tool did, and the same when none of its calls worked. */
type Words = readonly [did: string, couldNot: string]

const files: Words = ['Worked on files', 'Couldn’t edit files']
const memory: Words = ['Used memory', 'Couldn’t use memory']
const todos: Words = ['Kept a to-do list', 'Couldn’t update its to-do list']
const audio: Words = ['Worked on audio', 'Couldn’t make audio']
const browser: Words = ['Used the browser', 'Couldn’t use the browser']
/** What the browser was asked to do, by the tool's name alone: which page, and what was typed, aren't shown. */
const browserActions: Record<string, string> = {
  browser_navigate: 'Open a page',
  browser_snapshot: 'Read the page',
  browser_click: 'Click',
  browser_type: 'Type',
  browser_press: 'Press a key',
  browser_scroll: 'Scroll',
  browser_back: 'Go back',
  browser_vision: 'Look at the page',
  browser_screenshot: 'Take a picture of the page',
  browser_get_images: 'Look for pictures',
  browser_console: 'Check the page’s log'
}
const discovery: Words = ['Looked for tools', 'Couldn’t look for tools']
const unknown: Words = ['Used another tool', 'Couldn’t use another tool']

/**
 * The first words say what was tried, not that it came off: "Worked on files", not "Edited files".
 * Hermes's history leaves out which calls failed, so in a chat loaded afresh a failed one looks done.
 */
const known: Record<string, Words> = {
  read_file: ['Looked at files', 'Couldn’t read files'],
  read_terminal: ['Looked at the terminal', 'Couldn’t read the terminal'],
  skill_view: ['Used a skill', 'Couldn’t use a skill'],
  skills_list: ['Checked skills', 'Couldn’t check skills'],
  skill_manage: ['Worked on a skill', 'Couldn’t update a skill'],
  write_file: files,
  patch: files,
  terminal: ['Ran commands', 'Couldn’t run commands'],
  execute_code: ['Ran code', 'Couldn’t run code'],
  process_manage: ['Managed a running command', 'Couldn’t manage a running command'],
  close_terminal: ['Used the terminal', 'Couldn’t close the terminal'],
  search_files: ['Searched files', 'Couldn’t search files'],
  session_search: ['Searched earlier chats', 'Couldn’t search earlier chats'],
  web_search: ['Searched the web', 'Couldn’t search the web'],
  web_extract: ['Looked at web pages', 'Couldn’t read web pages'],
  x_search: ['Searched X', 'Couldn’t search X'],
  delegate_task: ['Asked a helper', 'Couldn’t ask a helper'],
  memory,
  hindsight_retain: memory,
  hindsight_recall: memory,
  todo: todos,
  todo_list: todos,
  cronjob: ['Worked on routines', 'Couldn’t change routines'],
  text_to_speech: audio,
  fish_speak: audio,
  vision_analyze: ['Looked at an image', 'Couldn’t look at an image'],
  image_generate: ['Worked on an image', 'Couldn’t make an image'],
  tool_search: discovery,
  tool_describe: discovery,
  // Runs a tool that `tool_search` found. Which one is in what it was given, which isn't shown.
  tool_call: ['Used a connected tool', 'Couldn’t use a connected tool']
}

/** Reasoning that comes as a tool call isn't a tool someone would know, and stays private. */
export const reasoning = /^(?:think|thinking|reason|reasoning|sequential_?thinking)$/i
/** What a tool's name is made of. Anything else in its place isn't shown. */
const plainName = /^[a-z_][\w-]{0,95}$/i
/** An MCP server's tool, as Hermes names it: the server, then what the tool does. */
const serverTool = /^mcp__(.+?)__(.+)$/i

/** A part of a name that's an account's or a connection's ID, or a key, rather than a word. */
function looksLikeId(part: string): boolean {
  return part.length > 24 || /^\d{6,}$/.test(part) || (part.length >= 8 && /\d/.test(part) && /[a-z]/i.test(part))
}

/** `search_siteCatalog` as words: "search site catalog". */
function wordsOf(name: string): string[] {
  return name
    .split(/[_-]+/)
    .filter((part) => part !== '' && !looksLikeId(part))
    .flatMap((part) => part.replace(/([a-z\d])([A-Z])/g, '$1 $2').toLowerCase().split(' '))
}

const sentence = (words: readonly string[]) => words.join(' ').replace(/^./, (first) => first.toUpperCase())

/** A tool in words: what its line says, and for a server's the service and what it does there. */
interface Named {
  words: Words
  service: string | null
  action: string | null
}

const plain = (words: Words): Named => ({ words, service: null, action: null })
const using = (name: string): Words => [`Used ${name}`, `Couldn’t use ${name}`]

export function named(tool: string): Named {
  const mac = macAction(tool)
  if (mac) return plain([mac[1], mac[2]])
  if (Object.hasOwn(known, tool)) return plain(known[tool])
  if (tool.startsWith('browser_')) return { ...plain(browser), action: Object.hasOwn(browserActions, tool) ? browserActions[tool] : null }
  if (!plainName.test(tool)) return plain(unknown)
  const [, server, action] = serverTool.exec(tool) ?? []
  const does = wordsOf(action ?? tool.replace(/^mcp_+/i, ''))
  const service = server === undefined ? [] : wordsOf(server)
  if (service.length === 0) return plain(does.length > 0 ? using(does.join(' ')) : unknown)
  // Many servers say their own name again in each tool's.
  const repeats = does.length > service.length && service.every((word, at) => word === does[at])
  const title = service.map((word) => word[0].toUpperCase() + word.slice(1)).join(' ')
  return { words: using(title), service: title, action: sentence(repeats ? does.slice(service.length) : does) || null }
}

/** The steps worth telling: without reasoning, and without the search for a tool once one was used. */
export function toldSteps(steps: readonly ToolStep[]): readonly ToolStep[] {
  const tools = steps.filter(({ name }) => !reasoning.test(name))
  const used = tools.filter(({ name }) => named(name).words !== discovery)
  return used.length > 0 ? used : tools
}

/** A percentage a tool gave. Its own words can hold a path or a command, so nothing else of it shows. */
export const percentOf = ({ progress }: ToolStep) => (progress && /^\d{1,3}%$/.test(progress) ? progress : null)

const noCalls = (): Calls => ({ count: 0, failed: 0, active: 0, seconds: null })

/** A Mac app call that doesn't say what it did, among others that do. */
const otherMacAction = 'Another action'

/**
 * Each kind of tool in `steps` once, in the order they were first used; a service's tools are one kind.
 * So are the Mac's app and window calls, whose actions stay in the order they came: opening an app,
 * reading its window and pressing a key only make sense as a sequence.
 */
export function usedTools(steps: readonly ToolStep[]): UsedTool[] {
  const tools = new Map<string, Omit<UsedTool, 'label' | 'actions'> & { words: Words; actions: ServiceAction[] }>()
  for (const step of toldSteps(steps)) {
    const { words, service, action: does } = named(step.name)
    const onMac = isMacAppTool(step.name)
    const action = onMac ? (macOperationWords(step.operation) ?? otherMacAction) : does
    const kind = onMac ? 'mac app' : words[0]
    const tool = tools.get(kind) ?? { ...noCalls(), id: step.id, words, tool: step.name, service, actions: [], running: null, progress: null }
    tools.set(kind, tool)
    const counted: Calls[] = [tool]
    if (action !== null) {
      const before = onMac ? tool.actions.slice(-1) : tool.actions
      let asked = before.find(({ label }) => label === action)
      if (!asked) tool.actions.push((asked = { ...noCalls(), id: step.id, label: action }))
      counted.push(asked)
    }
    if (step.state === 'running') Object.assign(tool, { running: step.name, progress: percentOf(step) })
    for (const calls of counted) {
      calls.count += 1
      if (step.state === 'failed') calls.failed += 1
      if (step.state === 'running') calls.active += 1
      else if (step.duration !== undefined) calls.seconds = (calls.seconds ?? 0) + step.duration
    }
  }
  return [...tools.values()].map(({ words, actions, ...tool }) => {
    const none = tool.failed === tool.count
    // Looking for tools is one thing, however many looks it took.
    const calls = words === discovery ? { count: 1, failed: none ? 1 : 0, active: Math.min(tool.active, 1) } : {}
    return { ...tool, label: words[none ? 1 : 0], actions: actions.every(({ label }) => label === otherMacAction) ? [] : actions, ...calls }
  })
}

/** The closed line: what it says, and after it, quieter, how often or what didn't work. */
export interface ReceiptLine {
  title: string
  note: string | null
}

/**
 * One kind of tool says what it did, and two do in a session. For more, and in a Bot's chat, a count
 * keeps the line short: what they were is a click away. Calls that failed are always said, once.
 */
export function receiptLine(tools: readonly UsedTool[], session: boolean): ReceiptLine {
  if (tools.length === 1) return { title: tools[0].label, note: callsNote(tools[0]) }
  if (tools.every((tool) => tool.failed === tool.count)) return { title: `Tried ${tools.length} tools`, note: 'none worked' }
  const failed = tools.reduce((sum, tool) => sum + tool.failed, 0)
  if (!session || tools.length > 2) return { title: `Used ${tools.length} tools`, note: failedNote(failed) }
  // "Couldn’t …" has said its own already.
  const told = tools.reduce((sum, tool) => sum + (tool.failed === tool.count ? tool.failed : 0), 0)
  return { title: joined(tools[0].label, tools[1].label), note: failedNote(failed - told) }
}

/** "Used a skill and Harbor", "Searched the web and ran commands". */
function joined(first: string, second: string): string {
  const both = 'Used '
  if (first.startsWith(both) && second.startsWith(both)) return `${first} and ${second.slice(both.length)}`
  return `${first} and ${second[0].toLowerCase()}${second.slice(1)}`
}

/** After a label that says "Couldn’t …" itself when no call worked. */
export function callsNote({ count, failed, active }: Calls): string | null {
  if (active > 0) return activeNote(count, failed, active)
  if (count === 1) return null
  if (failed === count) return `tried ${count} times`
  return failed > 0 ? `${failed} of ${count} didn’t work` : `${count} times`
}

/** While one runs: how the ones before it went, and how many run together. */
function activeNote(count: number, failed: number, active: number): string | null {
  const before = count - active
  const notes = [active > 1 ? `${active} at once` : null, before === 0 ? null : failed > 0 ? `${failed} of ${before} before didn’t work` : `${before} done`]
  return notes.filter(Boolean).join(' · ') || null
}

/** After what a service was asked to do, which reads the same whether it worked or not. */
export function actionNote(calls: Calls): string | null {
  if (calls.active > 0) return callsNote(calls) ?? 'now'
  if (calls.failed < calls.count) return callsNote(calls)
  return calls.count === 1 ? 'didn’t work' : `tried ${calls.count} times, none worked`
}

export function failedNote(count: number): string | null {
  if (count === 0) return null
  return count === 1 ? '1 call didn’t work' : `${count} calls didn’t work`
}
