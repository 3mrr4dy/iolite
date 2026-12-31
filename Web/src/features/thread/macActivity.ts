import type { MacOperation } from '@/model/chat/macOperation'
import type { MacTool } from '@/model/chat/transcriptItem'

/** Display only the paired Mac tool name and its kind of operation. Other arguments, paths and output stay out of Simple view. */
const macActions = {
  mac_run: ['Running a command on Mac', 'Ran commands on Mac', 'Couldn’t run commands on Mac'],
  mac_read: ['Reading a file on Mac', 'Read a file on Mac', 'Couldn’t read a file on Mac'],
  mac_write: ['Writing a file on Mac', 'Wrote a file on Mac', 'Couldn’t write a file on Mac'],
  mac_list: ['Listing files on Mac', 'Listed files on Mac', 'Couldn’t list files on Mac'],
  mac_search: ['Searching files on Mac', 'Searched files on Mac', 'Couldn’t search files on Mac'],
  mac_share_image: ['Sharing a Mac image', 'Shared a Mac image', 'Couldn’t share the Mac image'],
  mac_window: ['Working in a Mac window', 'Used a Mac window', 'Couldn’t use a Mac window'],
  mac_app: ['Checking an app on Mac', 'Used an app on Mac', 'Couldn’t access an app on Mac'],
  request_mac_action: ['Working with your Mac', 'Contacted your Mac', 'Couldn’t contact your Mac']
} as const satisfies Record<MacTool, readonly [string, string, string]>

export function macAction(name: string) {
  return Object.hasOwn(macActions, name) ? macActions[name as keyof typeof macActions] : undefined
}

/** What was asked, not that it came off: history leaves out which calls failed. */
const operationWords: Record<MacOperation, string> = {
  status: 'Check app',
  open: 'Open app',
  activate: 'Bring app forward',
  inspect: 'Read window',
  press: 'Press button',
  press_sequence: 'Press several buttons',
  fill_fields: 'Fill in fields',
  set_text: 'Fill in text',
  move: 'Move pointer',
  click: 'Click',
  double_click: 'Double-click',
  right_click: 'Right-click',
  drag: 'Drag',
  scroll: 'Scroll',
  key: 'Press key',
  type: 'Type text',
  screenshot: 'Take screenshot',
  read_screen: 'Read text on screen'
}

/** `null` for one that isn't on the list, also from an offline copy another version of the page wrote. */
export function macOperationWords(operation: string | undefined): string | null {
  return operation !== undefined && Object.hasOwn(operationWords, operation) ? operationWords[operation as MacOperation] : null
}
