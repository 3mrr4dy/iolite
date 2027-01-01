/** The accounts of one MCP server, in an app's sheet: this entry, the others with its address, and adding one more. */
import { Plus } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { SheetSection } from '@/features/profile/SheetForm'
import { anotherAccountDraft, otherAccounts } from '@/model/apps/mcpAccounts'
import type { MCPServer } from '@/model/apps/mcpServer'
import { type MCPServerList, serverStatus } from '@/model/apps/MCPServerList'

export function AppAccounts({ list, server, agentName, open, add }: {
  list: MCPServerList
  server: MCPServer
  agentName: string
  /** Shows another of its accounts in place of this one. */
  open: (name: string) => void
  /** Opens the form for one more account. */
  add: (server: MCPServer) => void
}) {
  const others = otherAccounts(server, list.servers)
  const canAdd = anotherAccountDraft(server) !== null
  if (!canAdd && others.length === 0) return null
  return (
    <SheetSection
      title={others.length > 0 ? `Accounts · ${others.length + 1}` : 'Accounts'}
      footer={
        others.length > 0
          ? `Each has its own sign-in, tools and switch. Tell ${agentName} which one to use by its name.`
          : `Another account is added beside this one under a name of its own. This one stays as it is.`
      }
    >
      {others.length > 0 && (
        <ul className="flex flex-col divide-y divide-border rounded-xl border border-border bg-surface">
          <li className="flex flex-col gap-0.5 px-3.5 py-2.5" aria-current="true">
            <span dir="auto" className="text-start text-[14px] [overflow-wrap:anywhere] text-ink">
              {server.name}
            </span>
            <span className="text-[12.5px] text-secondary-ink">Shown here</span>
          </li>
          {others.map((other) => {
            const status = serverStatus(list, other)
            return (
              <li key={other.name} className="flex items-center gap-3 px-3.5 py-2.5">
                <span className="flex min-w-0 flex-1 flex-col gap-0.5">
                  <span dir="auto" className="text-start text-[14px] [overflow-wrap:anywhere] text-ink">
                    {other.name}
                  </span>
                  <span className={`text-[12.5px] ${status.isProblem ? 'text-danger' : 'text-secondary-ink'}`}>{status.words ?? 'On'}</span>
                </span>
                <Button type="button" variant="outline" size="xs" aria-label={`Show ${other.name}`} onClick={() => open(other.name)}>
                  Show
                </Button>
              </li>
            )
          })}
        </ul>
      )}
      {canAdd && (
        <Button type="button" variant="outline" size="sm" className="self-start" onClick={() => add(server)}>
          <Plus aria-hidden="true" />
          Add Another Account…
        </Button>
      )}
    </SheetSection>
  )
}
