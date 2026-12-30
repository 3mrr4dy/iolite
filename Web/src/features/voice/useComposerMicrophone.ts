import { useEffect } from 'react'
import { useChatPreferences } from '@/features/settings/chatPreferences'
import { profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useModel } from '@/model/observable'
import { dictationStatus } from '@/model/voice/dictationStatus'
import { microphoneUnavailable } from '@/model/voice/microphone'

/** Resolve exactly the profile dictation and voice notes use. A new session has no thread yet. */
export function useComposerMicrophone(gateway: GatewayModel | null, contactId: string | null): boolean {
  const { showMicrophone } = useChatPreferences()
  const demo = !!gateway?.isDemo
  const contact = contactId ? gateway?.contact(contactId) : null
  const profile = contact && contact.kind !== 'room' ? profileOf(contact) : null
  const http = showMicrophone && !demo && (!contactId || contact) && gateway?.onlineLink &&
    !microphoneUnavailable() && typeof MediaRecorder !== 'undefined' ? gateway.http : null
  const status = useModel(http ? dictationStatus(http, profile) : null)

  useEffect(() => {
    if (!status) return
    const check = () => {
      if (!document.hidden) void status.refresh()
    }
    check()
    // A profile can be reconfigured while its composer stays open. Background tabs stay quiet.
    const timer = window.setInterval(check, 60_000)
    document.addEventListener('visibilitychange', check)
    window.addEventListener('focus', check)
    return () => {
      window.clearInterval(timer)
      document.removeEventListener('visibilitychange', check)
      window.removeEventListener('focus', check)
    }
  }, [status])

  return showMicrophone && (demo || status?.ready === true)
}
