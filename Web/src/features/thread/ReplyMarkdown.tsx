import type { ComponentProps } from 'react'
import { Streamdown } from 'streamdown'
import { deferredView } from '@/components/deferredView'
import { withMath } from '@/features/thread/mathText'

const noPlugins = {}
type Options = ComponentProps<typeof Streamdown>
const Formula = deferredView<Options>(
  () => import('./FormulaMarkdown').then(module => module.FormulaMarkdown),
  // A reply stays readable, including code and links, even offline.
  (_, props) => <Streamdown {...props} plugins={noPlugins} />
)

export function ReplyMarkdown({ children, ...props }: Options & { children: string }) {
  const text = props.parseIncompleteMarkdown ? children : withMath(children)
  if (!props.parseIncompleteMarkdown && text.includes('$$')) return <Formula {...props}>{text}</Formula>
  return <Streamdown {...props} plugins={noPlugins}>{text}</Streamdown>
}

// A single line of prose needs no Markdown tree. Admit only words and
// punctuation that cannot start markup or a link.
const prose = /^\p{L}[\p{L}\p{M}\p{N} ,،؛؟!?—–’'…-]*[.。]?$/u
export const isProse = (text: string) => !text.endsWith(' ') && prose.test(text)
