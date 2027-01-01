/** Several accounts of one MCP server: entries with the same address and names of their own. */
import { describe, expect, it, vi } from 'vitest'
import { addressHoldsKey, anotherAccountDraft, otherAccounts, serverNameProblem } from '@/model/apps/mcpAccounts'
import { draftBody, draftHasSecret, draftIsComplete, emptyServerDraft, makeServer } from '@/model/apps/mcpServer'
import { MCPServerList } from '@/model/apps/MCPServerList'

const mail = makeServer({ name: 'mail-work', url: 'https://mcp.example.com/mcp', auth: 'header' })

describe('names', () => {
  it('refuses one whose token Hermes would save over another’s', () => {
    for (const name of ['mail-work', 'mail_work', 'Mail Work']) expect(serverNameProblem(name, [mail])).toBeTruthy()
    expect(serverNameProblem('mail-home', [mail])).toBeNull()
  })

  it('never sends such an add', async () => {
    const http = vi.fn()
    const list = new MCPServerList('ops', { http: () => http as never, rpc: () => null, sessionId: () => null, isUnencrypted: () => false })
    list.servers = [mail]
    expect(await list.add({ ...emptyServerDraft(), name: 'Mail_Work', url: mail.url!, auth: 'token', token: 'secret' })).toBe(false)
    expect(http).not.toHaveBeenCalled()
    expect(list.problem).toContain('mail-work')
  })
})

it('finds the other accounts by address, whatever key it carries', () => {
  const other = makeServer({ name: 'mail-home', url: 'https://mcp.example.com/mcp/?key=2' })
  const servers = [mail, other, makeServer({ name: 'docs', url: 'https://docs.example.com/mcp' }), makeServer({ name: 'odd' }), makeServer({ name: 'odd2' })]
  expect(otherAccounts(mail, servers)).toEqual([other])
  expect(otherAccounts(servers[3]!, servers)).toEqual([])
  expect(addressHoldsKey(other.url!)).toBe(true)
  expect(addressHoldsKey(mail.url!)).toBe(false)
})

describe('the form for another account', () => {
  it('keeps the address and kind of sign-in, and asks for the token again', () => {
    const draft = anotherAccountDraft(mail)!
    expect(draft).toMatchObject({ name: '', url: mail.url, auth: 'token', token: '' })
    expect(draftIsComplete({ ...draft, name: 'mail-home' })).toBe(false)
  })

  it('asks for a program’s keys again, and treats them as secrets', () => {
    const draft = anotherAccountDraft(makeServer({ name: 'github', command: 'npx', args: ['-y', 'a server'], envNames: ['TOKEN'] }))!
    expect(draft).toMatchObject({ kind: 'program', command: 'npx', arguments: '-y "a server"', env: { TOKEN: '' } })
    expect(draftIsComplete({ ...draft, name: 'github-work' })).toBe(false)
    const filled = { ...draft, name: 'github-work', env: { TOKEN: 'new' } }
    expect(draftIsComplete(filled)).toBe(true)
    expect(draftHasSecret(filled)).toBe(true)
    expect(draftBody(filled, 'ops')).toMatchObject({ name: 'github-work', args: ['-y', 'a server'], env: { TOKEN: 'new' } })
  })

  it('isn’t offered for a plugin’s server or arguments it can’t repeat exactly', () => {
    expect(anotherAccountDraft(makeServer({ name: 'browser', command: 'x', plugin: 'web' }))).toBeNull()
    expect(anotherAccountDraft(makeServer({ name: 'q', command: 'x', args: ['{"a": 1}'] }))).toBeNull()
  })
})
