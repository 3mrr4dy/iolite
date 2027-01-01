/**
 * The status page of the WhatsApp Bot's profile. Registers itself when this module loads, and shows
 * only for that Bot where the gateway has the plugin. It only reads: nothing here sends, resends or
 * turns replies on.
 */
import { MessageCircle, RefreshCw } from 'lucide-react'
import { type ReactNode, useEffect, useRef } from 'react'
import { type ProfilePageProps, registerProfilePage } from '@/features/profile/extensions'
import { dateAndTime, ProfileFailure, ProfileForm, ProfileLoading, ProfileNote, ProfileRow, ProfileSection, relativeTime, SectionAction } from '@/features/profile/ProfileParts'
import { useModel } from '@/model/observable'
import type { DeskOutcomes, DeskQueue, DeskStatus, DeskSwitch, WorkerState } from '@/model/whatsapp/deskStatus'
import { type WhatsAppDesk, whatsAppDesk } from '@/model/whatsapp/WhatsAppDesk'

const workerWords: Record<WorkerState, string> = {
  ready: 'Ready',
  unreachable: 'Not responding',
  unexpected: 'Unexpected answer',
  not_configured: 'Not set up'
}

const switchWords: Record<DeskSwitch, string> = { on: 'On', off: 'Off', unreadable: 'Couldn’t be read' }

export function WhatsAppStatus({ desk, online }: { desk: WhatsAppDesk; online: boolean }) {
  useModel(desk)
  // Read once on opening. After a dropped connection it waits for Refresh, so a poor network can't use up the plugin's reads.
  const opened = useRef(false)
  useEffect(() => {
    if (!online) return desk.clear()
    if (opened.current) return
    opened.current = true
    void desk.refresh()
  }, [desk, online])
  useEffect(
    () => () => {
      opened.current = false
      desk.clear()
    },
    [desk]
  )

  const { status, failure, loading } = desk
  const refresh = <SectionAction label="Refresh" icon={RefreshCw} onClick={() => void desk.refresh()} disabled={!online || loading} />
  if (!status) {
    return (
      <ProfileForm>
        <ProfileSection title="Status" action={refresh}>
          {!online ? (
            <ProfileNote>The gateway is offline. Refresh once it’s back.</ProfileNote>
          ) : loading ? (
            <ProfileLoading label="Reading the status…" />
          ) : failure ? (
            <ProfileFailure message={failure} retry={() => desk.refresh()} />
          ) : (
            <ProfileNote>Refresh to read the status.</ProfileNote>
          )}
        </ProfileSection>
      </ProfileForm>
    )
  }
  return (
    <ProfileForm>
      <Setup status={status} refresh={refresh} />
      <Unconfirmed unconfirmed={status.unconfirmed} now={status.checkedAt} />
      <Queue queue={status.queue} now={status.checkedAt} />
      <Outcomes outcomes={status.outcomes} />
    </ProfileForm>
  )
}

function Setup({ status, refresh }: { status: DeskStatus; refresh: ReactNode }) {
  const { worker, configured, reception } = status
  const note = setupNote(status)
  return (
    <ProfileSection
      title={`Checked ${dateAndTime(status.checkedAt)}`}
      action={refresh}
      footer="On means it’s set up. Ready covers only the worker that writes the replies. Neither shows whether WhatsApp or the linked number is online."
    >
      {note && <ProfileNote tone="ink">{note}</ProfileNote>}
      {reception && <Line label="WhatsApp sender" value={switchWords[reception.sender]} />}
      {reception && <Line label="Replies to you" value={switchWords[reception.owner]} />}
      <Line label="Reply model" value={configured.assistant ? 'Set up' : 'Not set up'} />
      <Line label="Reply worker" value={workerWords[worker]} />
      {/* Without its bridge the worker already says Not set up. */}
      {!configured.ownerBridge && worker !== 'not_configured' && <Line label="Private chat" value="Not set up" />}
    </ProfileSection>
  )
}

/** What stops replies, or else what isn't known. Nothing when every check is on. */
function setupNote({ worker, configured, reception }: DeskStatus): string | null {
  const reasons = [
    reception?.sender === 'off' && 'Harkbook has no active default WuAPI sender.',
    reception?.owner === 'off' && 'Replies to you are turned off.',
    !configured.assistant && 'The reply model isn’t set up.'
  ].filter((reason) => reason !== false)
  if (reasons.length > 0) return ['The assistant can’t reply to you.', ...reasons, worker === 'ready' && 'The worker itself is ready.'].filter(Boolean).join(' ')
  if (!reception) return 'This plugin version doesn’t say whether the sender and replies to you are on. Update the plugin to see them.'
  if (reception.sender === 'unreadable' || reception.owner === 'unreadable') return 'Some of this couldn’t be read, so replies may be off. Refresh to check again.'
  return null
}

function Unconfirmed({ unconfirmed, now }: { unconfirmed: DeskStatus['unconfirmed']; now: number }) {
  const title = 'Waiting for confirmation, any age'
  if (unconfirmed === undefined) {
    return (
      <ProfileSection title={title}>
        <ProfileNote>This plugin version doesn’t count these. Update the plugin to see them.</ProfileNote>
      </ProfileSection>
    )
  }
  if (!unconfirmed) return <Unread title={title} />
  const { total, undated, oldest } = unconfirmed
  if (total === 0) {
    return (
      <ProfileSection title={title}>
        <ProfileNote>Nothing waiting for confirmation</ProfileNote>
      </ProfileSection>
    )
  }
  return (
    <ProfileSection title={title} footer="These replies may already have gone out. Don’t resend. Check the chat in WhatsApp.">
      <Line label="Not confirmed" value={total.toLocaleString()} />
      {undated > 0 && <Line label="Without a time" value={undated.toLocaleString()} />}
      <Line label="Oldest" value={oldest === null ? 'Unknown' : age(oldest, now)} />
    </ProfileSection>
  )
}

/** As it was when the gateway checked, by its clock, so never in the future. */
const age = (time: number, checked: number) => relativeTime(Math.min(time, checked), checked)

function Queue({ queue, now }: { queue: DeskQueue | null; now: number }) {
  if (!queue) return <Unread title="In the queue now" />
  const rows = some([
    ['Waiting', queue.waiting],
    ['In progress', queue.running],
    ['Waiting to try again', queue.retryWait],
    ['Interrupted', queue.leaseExpired]
  ])
  return (
    <ProfileSection title="In the queue now" footer={queue.fenced > 0 && startedWords(queue.fenced, queue.total)}>
      {rows.length === 0 ? <ProfileNote>Nothing waiting</ProfileNote> : rows.map(([label, value]) => <Line key={label} label={label} value={value.toLocaleString()} />)}
      {queue.oldestReceived !== null && <Line label="Oldest received" value={age(queue.oldestReceived, now)} />}
    </ProfileSection>
  )
}

/** Those that had begun sending are among the ones above, so this says so rather than adding a row. */
function startedWords(started: number, total: number): string {
  return `${started.toLocaleString()} of these ${total.toLocaleString()} had already started sending. If interrupted, that isn’t repeated.`
}

function Outcomes({ outcomes }: { outcomes: DeskOutcomes | null }) {
  const title = 'Status changed in the last 24 hours'
  if (!outcomes) return <Unread title={title} />
  const rows = some([
    ['Sent', outcomes.sent],
    ['Failed', outcomes.failed],
    ['Unknown', outcomes.unknown],
    ['Queued', outcomes.queued],
    ['Processing', outcomes.processing]
  ])
  return (
    <ProfileSection
      title={title}
      footer={
        rows.length > 0 && (
          <div className="flex flex-col gap-1">
            {outcomes.unknown > 0 && <p className="text-ink">Unknown may have gone out. Don’t resend. Check the chat in WhatsApp.</p>}
            {outcomes.sent > 0 && <p>Sent includes reactions, and doesn’t confirm delivery.</p>}
            <p>A reply can be in more than one of these lists, so don’t add them up.</p>
          </div>
        )
      }
    >
      {rows.length === 0 ? <ProfileNote>No status changes</ProfileNote> : rows.map(([label, value]) => <Line key={label} label={label} value={value.toLocaleString()} />)}
      {outcomes.lastChange !== null && <Line label="Last change" value={dateAndTime(outcomes.lastChange)} />}
    </ProfileSection>
  )
}

const some = (rows: Array<[string, number]>) => rows.filter(([, value]) => value > 0)

function Unread({ title }: { title: string }) {
  return (
    <ProfileSection title={title}>
      <ProfileNote>Couldn’t be read this time. Refresh to try again.</ProfileNote>
    </ProfileSection>
  )
}

function Line({ label, value }: { label: string; value: string }) {
  return (
    <ProfileRow>
      <span className="min-w-0 flex-1">{label}</span>
      <span className="text-right text-secondary-ink tabular-nums">{value}</span>
    </ProfileRow>
  )
}

const deskOf = ({ gateway, contact }: ProfilePageProps) => whatsAppDesk(gateway, contact)

registerProfilePage({
  id: 'whatsapp',
  title: 'WhatsApp Status',
  icon: MessageCircle,
  availability: deskOf,
  render: (props) => {
    const desk = deskOf(props)
    return desk && <WhatsAppStatus desk={desk} online={props.gateway.linkState.kind === 'online'} />
  }
})
