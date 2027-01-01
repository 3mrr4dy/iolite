/** What a command runs, and nothing it was given: "npm test" for `cd ~/site && TOKEN=x npm test -- --grep y`. */
import { str } from '@/gateway/json'

/** Programs whose first word after them says what they do. */
const withVerbs = new Set(['npm', 'pnpm', 'yarn', 'bun', 'git', 'gh', 'docker', 'brew', 'cargo', 'go', 'swift', 'kubectl', 'pip', 'uv', 'make', 'wrangler', 'systemctl'])
/** The words that say so. Any other could be a name or a value. */
const verbs = new Set(['add', 'apply', 'audit', 'branch', 'build', 'check', 'checkout', 'clean', 'clone', 'commit', 'compose', 'deploy', 'dev', 'diff', 'exec', 'fetch', 'get', 'images', 'info', 'init', 'install', 'issue', 'lint', 'list', 'log', 'logs', 'merge', 'outdated', 'package', 'pr', 'ps', 'publish', 'pull', 'push', 'rebase', 'remove', 'reset', 'restart', 'restore', 'run', 'search', 'show', 'start', 'stash', 'status', 'stop', 'switch', 'sync', 'tag', 'test', 'typecheck', 'uninstall', 'update', 'upgrade', 'version'])
const before = new Set(['sudo', 'env', 'time', 'nohup', 'exec', 'command'])

export function commandName(command: unknown): string | undefined {
  const words = Array.isArray(command) ? command.map((word) => str(word) ?? '') : (str(command) ?? '').trim().split('\n')[0].split(/\s+/)
  // Moving to a folder first isn't what it does.
  const start = words[0] === 'cd' && words.includes('&&') ? words.indexOf('&&') + 1 : 0
  const rest = words.slice(start)
  while (rest.length > 0 && (before.has(rest[0]) || /^\w+=/.test(rest[0]))) rest.shift()
  const program = rest[0]?.split('/').pop() ?? ''
  if (!/^[a-z][a-z0-9_-]{0,23}$/.test(program)) return undefined
  return withVerbs.has(program) && verbs.has(rest[1]) ? `${program} ${rest[1]}` : program
}
