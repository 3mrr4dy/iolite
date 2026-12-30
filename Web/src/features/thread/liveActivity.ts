/**
 * What a running tool is doing, in words made from its name only. What it was given, what it says while it runs and what came of it can hold paths,
 * commands and secrets, so those stay in the Advanced view (`usedTools.ts` has the finished turn's).
 */
import { macAction } from '@/features/thread/macActivity'
import { named, reasoning } from '@/features/thread/usedTools'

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
