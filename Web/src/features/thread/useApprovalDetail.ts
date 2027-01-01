import { useEffect } from 'react'
import { chatApproval, notAsking, profileApproval } from '@/model/chat/approvalModes'
import type { Contact } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useModel } from '@/model/observable'

/** The mode belongs next to the Approvals menu item. It doesn't take space in the conversation. */
export function useApprovalDetail(gateway: GatewayModel | null, contact: Contact | null, session: string | null) {
  const chat = useModel(gateway && contact ? chatApproval(gateway, contact) : null)
  const profile = useModel(gateway && contact ? profileApproval(gateway, contact) : null)
  const online = gateway?.linkState.kind === 'online'
  const connection = gateway?.connection
  useEffect(() => {
    if (!online || !connection) return
    chat?.ensure(connection)
    profile?.ensure(connection)
  }, [chat, profile, online, connection, session])

  if (!chat || !profile) return undefined
  switch (notAsking(chat, profile, session)) {
    case 'chat': return 'Not asking in this chat'
    case 'profile': return 'Not asking in any chat'
    case 'unsure': return 'Approval mode unconfirmed'
    default: return undefined
  }
}
