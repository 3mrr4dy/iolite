/**
 * Port of UsualUI/Thread/ApprovalCard.swift: the Bot asking to run a command, or in a sandbox to open
 * a folder or reach a site, answered right in the chat or room. Allow once is the default: filled, and
 * what Return does while the message box is empty. The Simple view leads with what a command does in
 * plain words, keeps the command behind Show Command, and offers Don't allow and Allow once, with the
 * wider allows in More. Always allow asks first, since it outlasts the chat. In a chat, More also has
 * Don't Allow and Stop and the chat's approval settings. A Bot using your Mac asks to bring an app to
 * the front with all four answers in sight: once, for the task, always, or not.
 */
import { AppWindowMac, Check, ChevronDown, ChevronRight, CircleStop, Folder, Globe, ShieldCheck, SquareTerminal, X } from 'lucide-react'
import { useId, useState } from 'react'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { approvalKeyChoice } from '@/features/composer/approvalKeys'
import { useChatPreferences } from '@/features/settings/chatPreferences'
import { Confirm } from '@/features/settings/gateway/Confirm'
import { cn } from '@/lib/utils'
import { approvalHeading, type ApprovalKind, plainDescription } from '@/model/chat/approvalWords'
import type { ApprovalChoice } from '@/model/chat/prompts'
import { CardActions, CardButton, CardCode, CardHeader, CardNote, CardOffline, CardSurface } from '@/features/thread/cards/Card'
import { useChosen } from '@/features/thread/cards/cardPlace'

/** What the card shows of an approval: a chat's `ApprovalPrompt`, or a room member's. */
export interface ApprovalShown {
  command: string
  description: string
  choices: readonly ApprovalChoice[]
  kind?: ApprovalKind
  readWrite?: boolean
  bundle?: string
}

const chatTitles: Record<ApprovalChoice, string> = { once: 'Allow once', session: 'Allow in this chat', always: 'Always allow', deny: 'Don’t allow' }

const titleOf = (choice: ApprovalChoice, kind: ApprovalKind) => (kind === 'app' && choice === 'session' ? 'Allow for task' : chatTitles[choice])

/** An app's allows, which the paired Mac keeps and Hermes doesn't. */
const appExplanations: Record<Exclude<ApprovalChoice, 'deny'>, string> = {
  once: 'Brings it to the front for this step only.',
  session: 'Lets this task bring apps to the front until it ends.',
  always: 'Saved for this app on the paired Mac. You can remove it in Mac Access.'
}

/** What a choice covers, from Hermes. On a folder or site, `once` lasts until the sandbox is switched off and `always` saves the rule. */
function explanation(choice: ApprovalChoice, kind: ApprovalKind, agentName: string): string {
  if (kind === 'app') return choice === 'deny' ? `Leaves your apps as they are. ${agentName} is told and carries on.` : appExplanations[choice]
  const command = kind === 'command'
  switch (choice) {
    case 'once':
      return command ? 'Runs this command this time only.' : 'Allows it until the sandbox is switched off.'
    case 'session':
      return command ? 'Allows commands like this one for the rest of this chat.' : 'Allows it for the rest of this chat.'
    case 'always':
      return command ? `Allows commands like this one in every chat with ${agentName}, from now on.` : `Saves it as a rule for ${agentName}, from now on.`
    case 'deny':
      return `Doesn’t run it. ${agentName} is told and carries on.`
  }
}

/** The line over the buttons for a choice that covers more than this once. */
function scope(choice: ApprovalChoice, kind: ApprovalKind, agentName: string): string | null {
  if (kind === 'app') {
    if (choice === 'session') return '“Allow for task” covers bringing apps to the front until this task ends.'
    return choice === 'always' ? '“Always allow” covers this app on the paired Mac. You can remove it in Mac Access.' : null
  }
  const command = kind === 'command'
  switch (choice) {
    case 'session':
      return command ? '“Allow in this chat” covers commands like this one until the chat ends.' : '“Allow in this chat” covers it until the chat ends.'
    case 'always':
      return command ? `“Always allow” covers commands like this one in every chat with ${agentName}.` : `“Always allow” saves it as a rule for ${agentName}.`
    case 'once':
      return command ? null : '“Allow once” lasts until the sandbox is switched off.'
    default:
      return null
  }
}

const icons = { command: SquareTerminal, folder: Folder, site: Globe, app: AppWindowMac }

/** What the card says for the moment it takes to fold away. */
const answered: Record<ApprovalChoice, string> = { once: 'Allowed once', session: 'Allowed in this chat', always: 'Always allowed', deny: 'Not allowed' }

export function ApprovalCard({
  approval,
  agentName,
  onAnswer,
  onDenyAndStop,
  onSettings,
  disabled = false
}: {
  approval: ApprovalShown
  agentName: string
  onAnswer: (choice: ApprovalChoice) => void
  /** Doesn't allow it and stops the reply. Absent where there's no reply of the chat's own to stop, as in a room. */
  onDenyAndStop?: () => void
  /** Opens the chat's approval settings. */
  onSettings?: () => void
  disabled?: boolean
}) {
  const { advancedView } = useChatPreferences()
  const [showsCommand, setShowsCommand] = useState(false)
  const [pressed, setPressed] = useState<ApprovalChoice | null>(null)
  const [confirms, setConfirms] = useState(false)
  const chosen = useChosen(pressed)
  const commandId = useId()
  const kind = approval.kind ?? 'command'
  const isApp = kind === 'app'
  const heading = approvalHeading(approval, agentName)
  const words = plainDescription({ kind, command: approval.command, description: approval.description })
  const offers = (choice: ApprovalChoice) => approval.choices.includes(choice)
  const wider = (['session', 'always'] as const).filter(offers)
  const answer = (choice: ApprovalChoice) => {
    setPressed(choice)
    onAnswer(choice)
  }
  /** What a button does: “Always allow” asks first. */
  const press = (choice: ApprovalChoice) => (choice === 'always' ? setConfirms(true) : answer(choice))
  // Why it may keep asking: the gateway decides which allows a request can have.
  const onlyOnce = !isApp && wider.length === 0 && offers('once') && onSettings !== undefined

  const button = (choice: ApprovalChoice) => (
    <Tooltip key={choice}>
      <TooltipTrigger asChild>
        <CardButton tone={choice === 'once' ? 'primary' : 'quiet'} disabled={disabled} onClick={() => press(choice)} className="whitespace-nowrap" aria-description={explanation(choice, kind, agentName)}>
          {titleOf(choice, kind)}
        </CardButton>
      </TooltipTrigger>
      <TooltipContent>{explanation(choice, kind, agentName)}</TooltipContent>
    </Tooltip>
  )

  // The Advanced view has the wider allows as buttons of their own, and so does an app in both.
  const showsWider = advancedView || isApp
  const inMenu = showsWider ? [] : wider
  // Hermes's approval settings hold no app.
  const settings = isApp ? undefined : onSettings
  const more = (inMenu.length > 0 || onDenyAndStop || settings) && (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <CardButton disabled={disabled} aria-description={inMenu.length > 0 ? 'Allows more than this once, and more' : 'More ways to answer, and settings'} className="gap-1">
          More
          <ChevronDown className="size-3.5 opacity-70" aria-hidden="true" />
        </CardButton>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="start" className="max-w-80">
        {inMenu.map((choice) => (
          <DropdownMenuItem key={choice} disabled={disabled} onSelect={() => press(choice)} className="flex-col items-start gap-0.5">
            <span className="text-[13px] font-medium">{titleOf(choice, kind)}</span>
            <span className="text-[12px] text-secondary-ink">{explanation(choice, kind, agentName)}</span>
          </DropdownMenuItem>
        ))}
        {inMenu.length > 0 && (onDenyAndStop || settings) && <DropdownMenuSeparator />}
        {onDenyAndStop && (
          <DropdownMenuItem
            disabled={disabled}
            onSelect={() => {
              setPressed('deny')
              onDenyAndStop()
            }}
          >
            <CircleStop aria-hidden="true" />
            Don’t Allow and Stop
          </DropdownMenuItem>
        )}
        {settings && (
          <DropdownMenuItem onSelect={settings}>
            <ShieldCheck aria-hidden="true" />
            Approval Settings…
          </DropdownMenuItem>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )

  // A folder or site shows its path or host in both views, which reads as one; a command only once asked for in the Simple one.
  const showsCode = advancedView || kind !== 'command' || showsCommand
  const scopes = showsWider ? (['once', 'session', 'always'] as const).filter(offers).flatMap((choice) => scope(choice, kind, agentName) ?? []) : []

  return (
    <CardSurface
      label={`${heading}: ${advancedView && !isApp ? approval.command : words}`}
      onKeyDown={(event) => {
        // The message box's 1 and 2, with the focus on the card. Return stays with the button it's on.
        if (disabled || event.repeat || event.key === 'Enter') return
        // A key pressed in the card's menu or question reaches here too, from outside the card.
        if (!event.currentTarget.contains(event.target as Node)) return
        const choice = approvalKeyChoice(event.nativeEvent, true, approval.choices)
        if (!choice) return
        event.preventDefault()
        answer(choice)
      }}
    >
      <CardHeader icon={icons[kind]} title={heading}>
        {(advancedView ? approval.description : words) && <CardNote className={isApp ? 'whitespace-pre-line' : undefined}>{advancedView ? approval.description : words}</CardNote>}
        {!advancedView && kind === 'command' && (
          <button
            type="button"
            onClick={() => setShowsCommand(!showsCommand)}
            aria-expanded={showsCommand}
            aria-controls={showsCommand ? commandId : undefined}
            className="relative flex w-fit cursor-pointer items-center gap-0.5 rounded-md text-[13px] leading-5 text-secondary-ink outline-none hover:text-ink focus-visible:ring-[3px] focus-visible:ring-ring/50 max-sm:text-[14px] pointer-coarse:after:absolute pointer-coarse:after:-inset-x-2 pointer-coarse:after:-inset-y-3"
          >
            {showsCommand ? 'Hide Command' : 'Show Command'}
            <ChevronRight className={cn('size-3.5 transition-transform duration-150', showsCommand && 'rotate-90')} aria-hidden="true" />
          </button>
        )}
      </CardHeader>
      {showsCode && (
        <div className={cn(showsCommand && 'card-part-in')}>
          <CardCode id={commandId} folds>
            {approval.bundle ?? approval.command}
          </CardCode>
        </div>
      )}
      {/* What each wider allow covers, on every layout: a phone shows no tooltip. Each button's description says the same. */}
      {scopes.length > 0 && (
        <p aria-hidden="true" className="card-part px-3.5 pt-2 pb-1.5 text-[12.5px] leading-[18px] text-secondary-ink">
          {scopes.join(' ')}
        </p>
      )}
      {onlyOnce && <p className="px-3.5 pb-1.5 text-[12.5px] leading-[18px] text-secondary-ink">This one can only be allowed once, so you may be asked again.</p>}
      {disabled && <CardOffline />}
      {chosen ? (
        <p className="flex min-h-10 items-center justify-end gap-1.5 px-3.5 pb-2 text-[13px] font-medium text-ink">
          {chosen === 'deny' ? <X className="size-3.5" aria-hidden="true" /> : <Check className="size-3.5" aria-hidden="true" />}
          {isApp && chosen === 'session' ? 'Allowed for the task' : answered[chosen]}
        </p>
      ) : (
        <CardActions divided={showsCode && scopes.length === 0} start={<>{showsWider && wider.map((choice) => button(choice))}{more}</>}>
          {offers('deny') && button('deny')}
          {offers('once') && button('once')}
        </CardActions>
      )}
      <Confirm
        open={confirms && !disabled}
        onOpenChange={setConfirms}
        title={isApp ? `Always bring ${approval.command} to the front?` : kind === 'command' ? 'Always allow commands like this?' : 'Always allow this?'}
        message={
          isApp ? (
            <>
              {agentName} and your other Bots will be able to bring this app to the front on the paired Mac without asking, from now on:{' '}
              <bdi dir="ltr" className="font-mono text-[12.5px] break-all text-ink">
                {approval.bundle}
              </bdi>{' '}
              You can remove it in Mac Access.
            </>
          ) : (
          <>
            {kind === 'command' ? `${agentName} will run commands like this one without asking, in every chat, from now on:` : `${agentName} will be able to use this without asking, from now on:`}{' '}
            <bdi dir="ltr" className="line-clamp-4 font-mono text-[12.5px] break-all text-ink">
              {approval.command}
            </bdi>{' '}
            {onSettings ? 'You can remove the rule in Approval Settings.' : 'Hermes saves it as a rule.'}
          </>
          )
        }
        verb="Always Allow"
        onConfirm={() => answer('always')}
      />
    </CardSurface>
  )
}
