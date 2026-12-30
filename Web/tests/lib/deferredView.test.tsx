// @vitest-environment jsdom
import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { deferredView } from '@/components/deferredView'

let root: Root
let host: HTMLDivElement
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  host = document.body.appendChild(document.createElement('div'))
  root = createRoot(host)
})
afterEach(() => {
  act(() => root.unmount())
  host.remove()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const Loaded = ({ name }: { name: string }) => <p>Loaded {name}</p>

it('draws a preloaded view at once, without its placeholder', async () => {
  const load = vi.fn(async () => Loaded)
  const placeholder = vi.fn(() => <p>Waiting</p>)
  const View = deferredView(load, placeholder)
  View.preload()
  View.preload()
  await act(async () => {})
  act(() => root.render(<View name="Atlas" />))
  expect(host.textContent).toBe('Loaded Atlas')
  expect(placeholder).not.toHaveBeenCalled()
  expect(load).toHaveBeenCalledTimes(1)
})

it('says a load failed, and shows the view once a retry works', async () => {
  vi.spyOn(console, 'warn').mockImplementation(() => {})
  const load = vi.fn<() => Promise<typeof Loaded>>().mockRejectedValueOnce(new Error('offline')).mockResolvedValue(Loaded)
  const View = deferredView(load, ({ failed, retry }) => (failed ? <button onClick={retry}>Try Again</button> : <p>Waiting</p>))
  act(() => root.render(<View name="Atlas" />))
  expect(host.textContent).toBe('Waiting')
  await act(async () => {})
  expect(host.textContent).toBe('Try Again')
  await act(async () => host.querySelector('button')!.click())
  expect(host.textContent).toBe('Loaded Atlas')
})
