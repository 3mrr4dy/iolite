/**
 * The start page's Send: makes the session, then gives it the files, the model and the message. Until
 * the session exists everything stays on the start page. After that it's in the session's own box, and
 * goes from there, so a file or a model the gateway refuses never costs a second session or your words.
 */
import { composerState } from '@/features/composer/composerState'
import { moveVoiceNotes } from '@/features/composer/VoiceNoteParts'
import type { Attachment } from '@/model/chat/attachment'
import { newSessionDraft, sendFirstMessage } from '@/model/chat/newSession'
import { applyStartChoice, startSettings } from '@/model/chat/startSettings'
import { sessionContact, startDraftKey, workspaceOf } from '@/model/chat/workspace'
import type { GatewayModel } from '@/model/gateway/GatewayModel'
import { startFileKeeper } from './startFileKeeper'

/** The files waiting on the start page, beside `profile`'s draft. */
export const startFiles = (gateway: GatewayModel, profile = workspaceOf(gateway).newProfile) => composerState(gateway.id, startDraftKey(profile))

/** Something is written or attached for `profile`'s next session. */
export const hasStartDraft = (gateway: GatewayModel, profile: string) =>
  newSessionDraft(gateway, profile).text.trim() !== '' || startFiles(gateway, profile).attachments.length > 0

/** Another profile is for the session it was picked for: with nothing waiting there, the next one is on the shared profile. */
export function settleProfile(gateway: GatewayModel) {
  const workspace = workspaceOf(gateway)
  if (!hasStartDraft(gateway, workspace.newProfile)) workspace.useSharedProfile()
}

/** What Send takes from the start page, all as it was at the press: a voice note's words can take a while. */
export interface StartMessage {
  profile: string
  /** The whole message, with the notes on a picture or a voice note's words. */
  message: string
  /** The draft's own words. */
  words: string
  files: Attachment[]
}

/** `confirm` asks before a model that costs more. */
export async function startSession(gateway: GatewayModel, { profile, message, words, files }: StartMessage, confirm: (message: string) => Promise<boolean>) {
  const waiting = startFiles(gateway, profile)
  const settings = startSettings(gateway, profile)
  const plain = files.length === 0 && !settings.isPicked
  const sent = await sendFirstMessage(gateway, plain ? { profile, words, message } : {
    profile,
    words,
    message,
    hasFiles: files.length > 0,
    deliver: (id, whole, own) => {
      waiting.sent(files)
      moveVoiceNotes(gateway.id, startDraftKey(profile), sessionContact(id), files)
      void sendFromSession(gateway, id, { message: whole, words: own, files }, settings, confirm)
    }
  })
  if (sent && 'id' in sent) {
    // A real create response contains the model. The offline demo has no
    // response, so a plain first message needs the profile's model too.
    if (plain && gateway.isDemo) settings.showOn(gateway.thread(sessionContact(sent.id)), settings.take())
    startFileKeeper(gateway).forgetLost(profile)
  }
  // Another profile picked meanwhile is for the session after this one.
  if (sent && 'id' in sent && workspaceOf(gateway).newProfile === profile) settleProfile(gateway)
  return sent
}

async function sendFromSession(gateway: GatewayModel, id: string, first: { message: string; words: string; files: Attachment[] }, settings: ReturnType<typeof startSettings>, confirm: (message: string) => Promise<boolean>) {
  const contact = sessionContact(id)
  const thread = gateway.thread(contact)
  const box = composerState(gateway.id, contact)
  const draft = gateway.drafts.entry(contact)
  const choice = settings.take()
  draft.setText(first.words)
  box.addAttachments(first.files)
  const untouched = () => draft.text === first.words && box.attachments.length === first.files.length && first.files.every((file) => box.attachments.includes(file))
  const problem = await applyStartChoice(settings, choice, thread, confirm)
  if (problem) return thread.notice(`${problem} Your message wasn’t sent. It’s in the message box.`)
  // Sent or changed by you meanwhile: what's in the box is yours to send.
  if (!untouched() || !thread.canSend) return
  if (first.files.length === 0) {
    draft.setText('')
    thread.send(first.message)
  } else {
    // A file that can't go up says so on its chip, and all of it stays in the box.
    if (!(await thread.sendWithAttachments(first.message, first.files))) return
    if (draft.text === first.words) draft.setText('')
    box.sent(first.files)
  }
  gateway.drafts.save()
}
