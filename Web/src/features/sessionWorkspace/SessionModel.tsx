/** The open session's model, thinking and context, from its own header. Every change is this session's alone. */
import { useState } from 'react'
import { ContextGauge } from '@/features/composer/ChatModelSection'
import { fillingPercent, shortModel } from '@/features/composer/modelChoices'
import { ModelMenu, ModelTrigger, shownLevel, useModelPicking } from '@/features/composer/ModelPicker'
import type { ChatThread } from '@/model/chat/ChatThread'
import type { ChatModel } from '@/model/chat/chatModel'
import { useThread } from '@/model/react'
import { chatWarningText } from '@/model/usage/planLimit'

export function SessionModel({ contactId }: { contactId: string }) {
  const thread = useThread(contactId)
  return thread?.model ? <HeaderModel thread={thread} model={thread.model} /> : null
}

function HeaderModel({ thread, model }: { thread: ChatThread; model: ChatModel }) {
  const [open, setOpen] = useState(false)
  const context = thread.usage?.context
  const filling = !!context && context.percent >= fillingPercent
  const level = shownLevel(thread, model)
  return (
    <SessionMenu
      thread={thread}
      open={open}
      onOpenChange={setOpen}
      phone={false}
      trigger={
        <ModelTrigger
          thread={thread}
          model={model}
          title="Model, thinking and context for this session"
          aria-label={`Model and context: ${shortModel(model.name)}${level ? `, thinking ${level}` : ''}`}
          aria-description={context ? `Context ${context.percent} percent full` : undefined}
          className="max-w-[45%] shrink-0"
        >
          {/* Only worth the room once it matters. */}
          {filling && <span className="shrink-0 text-needs-you-ink tabular-nums">{context.percent}%</span>}
        </ModelTrigger>
      }
    />
  )
}

/** The phone's, opened from the title's menu. */
export function SessionModelSheet({ contactId, open, onOpenChange }: { contactId: string; open: boolean; onOpenChange: (open: boolean) => void }) {
  const thread = useThread(contactId)
  return thread?.model ? <SessionMenu thread={thread} open={open} onOpenChange={onOpenChange} phone /> : null
}

function SessionMenu({ thread, ...menu }: { thread: ChatThread; open: boolean; onOpenChange: (open: boolean) => void; phone: boolean; trigger?: React.ReactNode }) {
  const picking = useModelPicking(thread)
  const context = thread.usage?.context
  return (
    <>
      {/* Only the Bots' Make default uses these names, and a session has none. */}
      <ModelMenu {...menu} thread={thread} agentName="this session" agentDefault={undefined} picking={picking} load={() => thread.loadModels()}>
        {/* From 90%, where the model is changed; above the message box it waits until it's urgent. */}
        {thread.planLimitWarning && <p className="text-[12.5px] leading-snug text-needs-you-ink">{chatWarningText(thread.planLimitWarning, 'Hermes')}</p>}
        {thread.usage && context && <ContextGauge compact thread={thread} usage={thread.usage} context={context} />}
      </ModelMenu>
      {picking.alerts}
    </>
  )
}
