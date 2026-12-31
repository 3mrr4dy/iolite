/**
 * What kind of thing a paired Mac's app or window call did. Only these exact names are kept: the rest
 * of a call's arguments can hold typed text, window titles and paths, and a step is saved offline.
 */
import { field, rows, str, unwrappingObjectString } from '@/gateway/json'
import type { ToolStep } from '@/model/chat/transcriptItem'

const operations = {
  mac_app: ['status', 'open', 'activate'],
  mac_window: [
    'inspect', 'press', 'press_sequence', 'fill_fields', 'set_text', 'move', 'click', 'double_click', 'right_click', 'drag', 'scroll', 'key', 'type', 'screenshot', 'read_screen'
  ]
} as const

export type MacOperation = (typeof operations)[keyof typeof operations][number]

export const isMacAppTool = (name: string): name is keyof typeof operations => Object.hasOwn(operations, name)

/** Hermes's history wraps a call as `{calls: [{name, arguments}]}`. A batch says nothing about one step. */
export function macArguments(name: string, args: unknown): unknown {
  const wrapped = field(args, 'calls')
  if (wrapped === undefined) return args
  const calls = rows(wrapped)
  return calls.length === 1 && str(field(calls[0], 'name')) === name ? unwrappingObjectString(field(calls[0], 'arguments') ?? field(calls[0], 'args')) : undefined
}

/** Keeps an operation already known when `args` doesn't name one: a call's end may leave them out. */
export function readMacOperation(step: ToolStep, args: unknown): void {
  if (!isMacAppTool(step.name)) return
  const asked = str(field(macArguments(step.name, args), 'operation'))
  const operation = operations[step.name].find((known) => known === asked)
  if (operation !== undefined) step.operation = operation
}
