/**
 * A running turn's steps in the Simple view: what each tool is doing, in words made from its name and
 * state only. What it was given, what it says while it runs and what came of it can hold paths,
 * commands and secrets, so those stay in the Advanced view (`usedTools.ts` has the finished turn's).
 */
import { macAction } from '@/features/thread/macActivity'
import { named, reasoning, toldSteps } from '@/features/thread/usedTools'
import type { StepState, ToolStep } from '@/model/chat/transcriptItem'

const now: Record<string, string> = {
  read_file: 'Reading a file',
  read_terminal: 'Reading the terminal',
  skill_view: 'Reading a skill',
  skills_list: 'Checking its skills',
  skill_manage: 'Updating a skill',
  write_file: 'Writing a file',
  patch: 'Editing a file',
  terminal: 'Running a command',
  execute_code: 'Running code',
  process_manage: 'Managing a running command',
  close_terminal: 'Closing the terminal',
  search_files: 'Searching files',
  session_search: 'Searching earlier chats',
  web_search: 'Searching the web',
  web_extract: 'Reading a web page',
  x_search: 'Searching X',
  delegate_task: 'Asking a helper',
  memory: 'Using its memory',
  hindsight_retain: 'Saving to memory',
  hindsight_recall: 'Checking its memory',
  todo: 'Updating its to-do list',
  todo_list: 'Updating its to-do list',
  cronjob: 'Working on routines',
  text_to_speech: 'Making audio',
  fish_speak: 'Making audio',
  vision_analyze: 'Looking at an image',
  image_generate: 'Making an image',
  tool_search: 'Looking for tools',
  tool_describe: 'Looking for tools',
  tool_call: 'Using a connected tool'
}

/** What a running tool is doing, for someone who doesn't know its name: "Looking at an image", "Using Harbor". */
export function nowDoing(tool: string): string {
  const mac = macAction(tool)
  if (mac) return mac[0]
  if (Object.hasOwn(now, tool)) return now[tool]
  if (reasoning.test(tool)) return 'Thinking'
  return named(tool).words[0].replace(/^Used /, 'Using ')
}

/** One line of the open list: the same thing done again and again is one, with how many times. */
export interface LiveStep {
  id: string
  /** Hermes's name for it, for the icon. Never shown. */
  tool: string
  label: string
  /** What a connected service was asked to do: "Search catalog". */
  action: string | null
  state: StepState
  count: number
  /** How long the finished ones took together (seconds), when Hermes says. */
  seconds: number | null
}

export function liveSteps(steps: readonly ToolStep[]): LiveStep[] {
  const lines: LiveStep[] = []
  for (const { id, name, state, duration } of toldSteps(steps)) {
    const { words, action } = named(name)
    const label = state === 'running' ? nowDoing(name) : words[state === 'failed' ? 1 : 0]
    const last = lines.at(-1)
    if (last && state !== 'running' && last.state === state && last.label === label && last.action === action) {
      last.count += 1
      if (duration !== undefined) last.seconds = (last.seconds ?? 0) + duration
    } else lines.push({ id, tool: name, label, action, state, count: 1, seconds: duration ?? null })
  }
  return lines
}
