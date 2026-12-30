/** The page a session starts from: the chat's own message box, what it will run on, and the latest sessions. */
import { formatDate } from '@/lib/dateFormat'
import { useEffect, useRef, useState } from 'react'
import { attachmentsFrom } from '@/features/composer/attachments'
import { ChatDropZone } from '@/features/composer/ChatDropZone'
import { usesTouch } from '@/features/composer/keys'
import { MessageBox } from '@/features/composer/MessageBox'
import { ignoreHeldReturn } from '@/features/composer/messageBoxHooks'
import { shortModel } from '@/features/composer/modelChoices'
import { ModelMenu, ModelTrigger, shownLevel, useModelPicking } from '@/features/composer/ModelPicker'
import { SheetForm } from '@/features/profile/SheetForm'
import { Snippets } from '@/features/snippets/Snippets'
import { textDirection } from '@/lib/bidi'
import { cn } from '@/lib/utils'
import type { Attachment } from '@/model/chat/attachment'
import { newSessionDraft } from '@/model/chat/newSession'
import { type StartSettings, startSettings } from '@/model/chat/startSettings'
import { startDraftKey, type WorkspaceRow, workspaceOf } from '@/model/chat/workspace'
import { profileOf } from '@/model/contact'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { useModel } from '@/model/observable'
import { openHandlers } from './openSession'
import { SessionContext } from './SessionContext'
import { otherProfile } from './SessionSidebar'
import { startFileKeeper } from './startFileKeeper'
import { StartActions, StartFileNotes } from './StartNotes'
import { hasStartDraft, startFiles, type StartMessage } from './startSession'

const none: never[] = []

interface NewSessionProps {
  gateway: GatewayModel
  phone: boolean
  /** The latest few, to pick up from here. */
  recent: WorkspaceRow[]
  /** Why the last session couldn't start. What you wrote stays in the box. */
  problem: string | null
  /** Writing or attaching: the last problem is old news. */
  onEdit: () => void
  onStart: (first: StartMessage) => Promise<void>
  onSelect: (id: string) => void
  /** Opens a recent session beside the open ones. */
  onOpenTab: (id: string) => void
}

export function NewSession({ gateway, phone, recent, problem, onEdit, onStart, onSelect, onOpenTab }: NewSessionProps) {
  const workspace = useModel(workspaceOf(gateway))
  const profile = workspace.newProfile
  const draft = useModel(newSessionDraft(gateway, profile))
  const files = useModel(startFiles(gateway, profile))
  const settings = useModel(startSettings(gateway, profile))
  const link = gateway.onlineLink

  const keeper = useModel(startFileKeeper(gateway))
  useEffect(() => {
    keeper.follow(profile)
    void keeper.start(newSessionDraft(gateway, profile).text !== '')
  }, [gateway, keeper, profile])
  // Files came back on a Bot's profile, with nothing else waiting here: the page opens on them, as it does for a draft's words.
  useEffect(() => {
    const to = keeper.resume
    if (!to || !workspace.profiles.has(to)) return
    keeper.resume = null
    if (!hasStartDraft(gateway, workspace.newProfile)) workspace.chooseProfile(to)
  })
  const picker = useRef<HTMLInputElement>(null)
  const [choosingPrompt, setChoosingPrompt] = useState(false)
  const write = (text: string) => {
    onEdit()
    draft.setText(text)
    files.requestFocus()
  }

  const ready = gateway.isDemo || !!link
  const waiting = ready ? null : gateway.linkState.kind === 'offline' ? 'You’re offline. What you write is kept until you can send it.' : 'Connecting… You can write meanwhile.'
  const { creating } = workspace
  const add = (picked: Attachment[]) => {
    onEdit()
    files.addAttachments(picked)
  }
  // This draw's profile and words, so Send keeps to them however long a voice note's words take.
  const written = draft.text
  const canSend = ready && !creating && !keeper.isReading
  // Only once the list has come: the recent sessions go in the same place.
  const offersActions = recent.length === 0 && (gateway.isDemo || workspace.loadedOn !== null) && !workspace.loading && !creating && draft.text === '' && files.attachments.length === 0
  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto px-3 pb-10 sm:px-6">
      <ChatDropZone enabled={!creating} onDrop={add} />
      {/* Held from the top, so the box stays put when the recent ones arrive or a draft grows. */}
      <div className={cn('mx-auto flex w-full max-w-[680px] flex-col', phone ? 'pt-[clamp(1rem,9vh,5rem)]' : 'pt-[clamp(2rem,18vh,11rem)]')}>
        <h1 className="text-center text-[24px] leading-8 font-semibold tracking-tight text-balance">What are you working on?</h1>
        <div role="group" aria-label="New session" aria-describedby={problem || waiting ? 'session-start-note' : undefined} className="mt-6">
          <MessageBox
            // A box per profile: words still being dictated land in the draft they were for.
            key={startDraftKey(profile)}
            conversation={startDraftKey(profile)}
            gatewayId={gateway.id}
            text={draft.text}
            onText={(text) => {
              onEdit()
              draft.setText(text)
            }}
            placeholder="Describe a task or ask a question"
            label="First message"
            sendLabel="Send first message"
            isRunning={false}
            canSend={canSend}
            cantSend={creating ? 'The session is starting.' : waiting ?? (keeper.isReading ? 'Your files are still being restored.' : null)}
            stopLabel="Stop"
            accent={null}
            attaching={{
              attachments: files.attachments,
              add,
              remove: (file) => {
                onEdit()
                files.removeAttachment(file.id)
              },
              update: (file) => files.replaceAttachment(file),
              canSend,
              isUploading: creating,
              takesVoiceNotes: true,
              // The start clears what it sent. The box doesn't, as you may have written more by then.
              send: async (message, going) => {
                await onStart({ profile, message, words: written, files: going })
                return false
              },
              sent: (sent) => files.sent(sent)
            }}
            quotes={none}
            onQuotes={() => undefined}
            transcriptionContactId={gateway.contacts.find((contact) => contact.kind === 'agent' && profileOf(contact) === profile)?.id ?? null}
            // The box empties itself as it sends; the words stay here until a session has them.
            send={(text) => {
              draft.setText(text)
              void onStart({ profile, message: text, words: text, files: none })
            }}
            stop={() => undefined}
            focusRequests={files.focusRequests}
            phone={phone}
          />
        </div>
        <div className="mt-1.5 flex min-h-8 items-center justify-between gap-2 px-1">
          <StartModel key={profile} gateway={gateway} settings={settings} phone={phone} disabled={creating} />
          <SessionContext gateway={gateway} workspace={workspace} />
        </div>
        {problem ? (
          <p id="session-start-note" role="alert" dir="auto" className="session-fade px-3 pt-2 text-[13px] leading-[18px] wrap-anywhere text-danger">{problem}</p>
        ) : waiting && (
          <p id="session-start-note" role="status" dir="auto" className="session-fade px-3 pt-2 text-[13px] leading-[18px] text-secondary-ink">{waiting}</p>
        )}
        <StartFileNotes keeper={keeper} profile={profile} />
        <input ref={picker} type="file" multiple hidden tabIndex={-1} aria-hidden="true" onChange={(event) => {
          const input = event.currentTarget
          const picked = Array.from(input.files ?? [])
          input.value = ''
          if (picked.length === 0) return
          void attachmentsFrom(picked).then((ready) => {
            add(ready)
            // By touch, the keyboard waits for a tap.
            if (!usesTouch()) files.requestFocus()
          })
        }} />
        {offersActions && (
          <StartActions
            attach={() => picker.current?.click()}
            prompts={() => {
              ignoreHeldReturn()
              setChoosingPrompt(true)
            }}
            plan={() => {
              // The Return that pressed it, still held, mustn't send.
              ignoreHeldReturn()
              write('Help me plan ')
            }}
          />
        )}
        <Snippets
          open={choosingPrompt}
          onOpenChange={(open) => {
            setChoosingPrompt(open)
            if (open) return
            ignoreHeldReturn()
            if (!usesTouch()) setTimeout(() => files.requestFocus())
          }}
          gateway={gateway}
          insert={(text) => write(draft.text + text)}
          draft={draft.text}
        />
        {/* A phone's list is one step back, with all of them. */}
        {!phone && recent.length > 0 && (
          <section aria-label="Recent sessions" className="session-fade mt-8">
            <h2 className="px-3 pb-1.5 text-[13px] text-secondary-ink">Pick up where you left off</h2>
            {recent.map((item) => <RecentSession key={item.id} item={item} onSelect={onSelect} onOpenTab={onOpenTab} />)}
          </section>
        )}
      </div>
    </div>
  )
}

/** The model and thinking level the session starts with, from the gateway's own catalogue. */
function StartModel({ gateway, settings, phone, disabled }: { gateway: GatewayModel; settings: StartSettings; phone: boolean; disabled: boolean }) {
  const [open, setOpen] = useState(false)
  const picking = useModelPicking(settings)
  const link = gateway.onlineLink
  const [tries, setTries] = useState(0)
  /** Which read of the catalogue has ended, so a new connection's counts as loading from its first draw. */
  const read = `${gateway.connection}/${tries}`
  const [done, setDone] = useState<string | null>(null)
  useEffect(() => {
    let gone = false
    void settings.load().then(() => !gone && setDone(read))
    return () => {
      gone = true
    }
  }, [settings, link, read])
  const { model } = settings
  if (!model && settings.modelProviders.length === 0) {
    // Offline, the line below the box says why.
    if (gateway.isDemo || !link) return <span />
    if (done !== read) return <span role="status" aria-label="Loading models" className="mx-2 h-4 w-32 rounded-full bg-ink/8 motion-safe:animate-pulse" />
    return (
      <span role="status" className="flex min-w-0 items-center gap-1 ps-2 text-[13px] text-secondary-ink">
        <span className="truncate">Models didn’t load.</span>
        <button type="button" onClick={() => setTries(tries + 1)} className="shrink-0 cursor-pointer rounded-md px-1.5 py-1 text-ink outline-none hover:bg-ink/6 focus-visible:ring-2 focus-visible:ring-ring pointer-coarse:min-h-11">Try again</button>
      </span>
    )
  }
  const level = model && shownLevel(settings, model)
  return (
    <>
      <ModelMenu
        thread={settings}
        agentName="this session"
        agentDefault={undefined}
        picking={picking}
        phone={phone}
        align="start"
        open={open}
        onOpenChange={setOpen}
        load={() => settings.load()}
        reset={settings.isPicked ? () => settings.reset() : null}
        trigger={
          <ModelTrigger
            thread={settings}
            model={model}
            disabled={disabled}
            title="Model and thinking for this session"
            aria-label={model ? `Model for this session: ${shortModel(model.name)}${level ? `, thinking ${level}` : ''}` : 'Choose a model for this session'}
            {...(phone && { onClick: () => setOpen(true), 'aria-haspopup': 'dialog' as const })}
          />
        }
      />
      {picking.alerts}
    </>
  )
}

function RecentSession({ item, onSelect, onOpenTab }: { item: WorkspaceRow } & Pick<NewSessionProps, 'onSelect' | 'onOpenTab'>) {
  const title = item.title.trim() || 'Untitled session'
  const profile = otherProfile(item)
  return (
    <button type="button" title={profile ? `${title} · ${profile}` : title}
      {...openHandlers(() => onSelect(item.id), item.unavailable ? undefined : () => onOpenTab(item.id))}
      className="flex min-h-9 w-full cursor-pointer items-center gap-4 rounded-[10px] px-3 text-start outline-none hover:bg-ink/5 focus-visible:ring-[3px] focus-visible:ring-ring/50 motion-safe:transition-colors pointer-coarse:min-h-11">
      <span className="flex min-w-0 flex-1"><span dir={textDirection(title)} className="max-w-full truncate text-[14px] leading-6">{title}</span></span>
      <span className="shrink-0 text-[13px] text-secondary-ink tabular-nums">{item.unavailable ? 'Unavailable' : item.running ? <span className="flex items-center gap-1.5"><span aria-hidden="true" className="session-working size-2 rounded-full bg-online" />Working</span> : item.draft ? 'Draft' : lastUsed(item.updatedAt)}</span>
    </button>
  )
}

/** The time for today, otherwise the day. */
function lastUsed(at: number) {
  if (!at) return ''
  const date = new Date(at)
  const today = date.toDateString() === new Date().toDateString()
  return formatDate(date, today ? 'time' : 'dayMonth')
}

/** The session is made and waits: its model costs more than the profile's. */
export function PricierModel({ message, answer }: { message: string; answer: (yes: boolean) => void }) {
  return (
    <SheetForm title="Start on this model?" cancel={() => answer(false)} action={{ title: 'Use Model and Send', perform: () => answer(true) }}>
      <p dir="auto" className="text-[13px] leading-5 text-ink [overflow-wrap:anywhere]">{message}</p>
      <p className="mt-2 text-[13px] leading-5 text-secondary-ink">If you cancel, nothing is sent. Your message waits in the new session.</p>
    </SheetForm>
  )
}
