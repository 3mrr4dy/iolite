/**
 * What a paired Mac tool was asked to do, in the few parts that are fit to show: the app, the kind of
 * action, why, and what stopped it. Typed text, field values, button labels, whole paths and whole
 * commands are never kept here.
 */
import { field, nonBlank, rows, str, unwrappingObjectString } from '@/gateway/json'
import { commandName } from '@/model/chat/commandName'
import { macArguments, readMacOperation } from '@/model/chat/macOperation'
import type { ToolStep } from '@/model/chat/transcriptItem'

/** Keep display details through object spreads, but out of the serialized offline transcript. */
export const macDetails = Symbol('macDetails')

export interface MacAct {
  app?: string
  bundle?: string
  /** How many buttons or fields. */
  count?: number
  /** Why, in the Bot's words: what the permission card on the Mac says too. */
  reason?: string
  /** A file's or folder's own name. */
  file?: string
  /** What it looked for in files. */
  query?: string
  /** The program a command ran: "git status". */
  program?: string
  /** The Mac's own code for what stopped it: "foreground_required". */
  error?: string
  /** The Mac answered while this app watched. History keeps no answers, so there it isn't known. */
  settled?: true
}

const longestReason = 240

const isMacTool = (name: string) => name.startsWith('mac_') || name === 'request_mac_action'

/** The last part of a path; none for "." and the like. */
export function fileName(path: string | undefined): string | undefined {
  const name = path?.trim().split('\n')[0].replace(/\/+$/, '').split('/').pop()
  return name && !/^[.~]*$/.test(name) ? name : undefined
}

function errorOf(result: unknown): string | undefined {
  const first = rows(field(result, 'results'))[0]
  for (const answer of [result, first, unwrappingObjectString(field(first, 'result'))]) {
    const code = str(field(answer, 'error'))
    if (code !== undefined && /^[a-z_]{3,40}$/.test(code)) return code
  }
  return undefined
}

/** Reads a Mac call's `args`, and its `result` once it ends live. */
export function readMacAct(step: ToolStep, args: unknown, result?: unknown): void {
  if (!isMacTool(step.name)) return
  readMacOperation(step, args)
  const given = macArguments(step.name, args)
  const text = (key: string) => nonBlank(str(field(given, key)))
  const act: MacAct = { ...step[macDetails] }
  const app = text('app_name')
  if (app && app.length <= 96 && !/[/\\\r\n]/.test(app)) act.app = app
  const bundle = text('bundle_id')
  if (bundle && /^[a-zA-Z0-9][a-zA-Z0-9.-]{2,154}$/.test(bundle)) act.bundle = bundle
  const several = ['buttons', 'fields'].map((key) => field(given, key)).find(Array.isArray)
  if (several) act.count = several.length
  const reason = text('reason')
  if (reason) act.reason = reason.length > longestReason ? `${reason.slice(0, longestReason).trimEnd()}…` : reason
  const file = fileName(text('path'))
  if (file) act.file = file
  const query = step.name === 'mac_search' ? text('text') : undefined
  if (query) act.query = query
  const program = commandName(field(given, 'command'))
  if (program) act.program = program
  if (result !== undefined) {
    act.settled = true
    const error = errorOf(result)
    if (error) act.error = error
  }
  if (Object.keys(act).length > 0) step[macDetails] = act
}
