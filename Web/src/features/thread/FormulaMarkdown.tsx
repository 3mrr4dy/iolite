/** Load the renderer and its fonts only when a completed block needs math. */
import 'katex/dist/katex.min.css'
import { createMathPlugin } from '@streamdown/math'
import type { ComponentProps } from 'react'
import { Streamdown } from 'streamdown'

// withMath has already separated inline formulas from literal dollar prices.
const plugins = { math: createMathPlugin({ singleDollarTextMath: false }) }

export function FormulaMarkdown(props: ComponentProps<typeof Streamdown>) {
  return <Streamdown {...props} plugins={plugins} />
}
