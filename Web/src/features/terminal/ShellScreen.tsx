import { FitAddon } from '@xterm/addon-fit'
import { Terminal, type ITheme } from '@xterm/xterm'
import '@xterm/xterm/css/xterm.css'
import { useEffect, useRef } from 'react'
import type { BotTerminal as TerminalModel } from '@/model/terminal/botTerminal'

/** The colours xterm.js draws with, from the page's terminal tokens. */
function terminalTheme(): ITheme {
  const style = getComputedStyle(document.documentElement)
  const read = (name: string) => style.getPropertyValue(name).trim() || undefined
  const names = ['black', 'red', 'green', 'yellow', 'blue', 'magenta', 'cyan', 'white'] as const
  const theme: ITheme = {
    background: read('--terminal-background'),
    foreground: read('--terminal-ink'),
    cursor: read('--terminal-ink'),
    cursorAccent: read('--terminal-background'),
    selectionBackground: read('--terminal-selected-tab')
  }
  const colours = theme as Record<string, string | undefined>
  names.forEach((name, index) => {
    colours[name] = read(`--terminal-ansi-${index}`)
    colours[`bright${name[0]!.toUpperCase()}${name.slice(1)}`] = read(`--terminal-ansi-${index + 8}`)
  })
  return theme
}

/** The shell's screen: xterm.js, fed what the Bot's shell printed, sized to the drawer. */
export function ShellScreen({ terminal }: { terminal: TerminalModel }) {
  const host = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const element = host.current
    if (!element) return
    const screen = new Terminal({
      theme: terminalTheme(),
      fontFamily: getComputedStyle(element).fontFamily,
      fontSize: 12,
      cursorBlink: true,
      scrollback: 5_000,
      allowProposedApi: false,
      screenReaderMode: false
    })
    const fit = new FitAddon()
    screen.loadAddon(fit)
    screen.open(element)
    const detach = terminal.attach({ output: (bytes) => screen.write(bytes), reset: () => screen.reset() })
    const typed = screen.onData((data) => terminal.send(data))
    const sized = () => {
      try {
        fit.fit()
      } catch {
        // Not laid out yet.
      }
      terminal.resize(Math.max(screen.cols, 20), Math.max(screen.rows, 4))
    }
    const observer = new ResizeObserver(sized)
    observer.observe(element)
    sized()
    screen.focus()
    return () => {
      observer.disconnect()
      typed.dispose()
      detach()
      screen.dispose()
    }
  }, [terminal])
  return <div ref={host} className="h-full w-full overflow-hidden p-2.5 font-mono" aria-label="Shell" />
}
