/** A chat's model list: services apart from who makes the models, in the demo only. */
import { expect, test } from '@playwright/test'

for (const width of [1200, 390]) {
  test(`finds a model by service, maker and Arabic name at ${width}px`, async ({ page }) => {
    await page.setViewportSize({ width, height: 844 })
    await page.goto('/g/demo-work/c/ops/profile')
    await page.getByRole('button', { name: 'Bot Settings' }).click()
    await page.getByRole('button', { name: 'Model: Claude Sonnet 5.5' }).click()
    const list = page.getByRole('listbox', { name: 'Models' })
    await expect(list.getByRole('option', { selected: true })).toContainText('Claude Sonnet 5.5')
    const provider = page.getByRole('button', { name: 'Provider: Anthropic' })
    await provider.click()
    const menu = page.getByRole('menu', { name: 'Provider: Anthropic' })
    await expect(menu.getByRole('menuitemradio', { name: 'Anthropic' })).toHaveAttribute('aria-checked', 'true')
    await menu.getByRole('menuitemradio', { name: 'OpenRouter' }).click()
    await expect(page.getByRole('button', { name: 'Provider: OpenRouter' })).toBeVisible()
    await expect(list.getByRole('option', { name: 'Grok 5' })).toBeVisible()
    const group = list.getByRole('group', { name: 'OpenRouter' })
    await expect(group.getByRole('option')).toHaveText(['Grok 5', 'DeepSeek V4'])
    await expect(group.locator(':scope > *')).toHaveCount(2)
    if (width === 1200) {
      const panel = page.getByRole('dialog', { name: 'Model and thinking' })
      const bounds = await panel.boundingBox()
      expect(bounds?.width).toBeLessThanOrEqual(310)
      expect(bounds?.height).toBeLessThanOrEqual(360)
    }
    await page.getByRole('combobox', { name: 'Search models' }).fill('ديبسيك')
    // Not pressed: the demo has no gateway to switch it.
    await expect(list.getByRole('option')).toHaveText(['DeepSeek V4'])
    await page.getByRole('button', { name: 'Clear search' }).click()
    await expect(list.getByRole('option')).toHaveCount(2)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  })
}

test('browses providers, adjusts reasoning and restores the new session default', async ({ page }, info) => {
  await page.setViewportSize({ width: 1200, height: 830 })
  await page.goto('/g/demo-work/sessions')
  const trigger = page.getByRole('button', { name: /^Model for this session:/ })
  await trigger.click()
  const dialog = page.getByRole('dialog', { name: 'Model and thinking' })
  const slider = dialog.getByRole('slider', { name: 'Effort' })
  await expect(slider).toHaveAttribute('aria-valuetext', 'Medium')
  await dialog.screenshot({ path: info.outputPath('picker.png'), animations: 'disabled' })
  const before = await dialog.boundingBox()
  await dialog.getByRole('button', { name: 'Provider: Anthropic' }).click()
  const providers = page.getByRole('menu', { name: 'Provider: Anthropic' })
  await expect(providers).toBeVisible()
  await page.screenshot({ path: info.outputPath('providers.png'), animations: 'disabled' })
  await providers.press('Escape')
  await expect(providers).toBeHidden()
  await expect(dialog.getByRole('combobox')).toBeFocused()
  await slider.press('End')
  await slider.press('Enter')
  await expect(slider).toHaveAttribute('aria-valuetext', 'Max')
  await expect(trigger).toHaveAccessibleName(/thinking Max/)
  expect((await dialog.boundingBox())?.x).toBe(before?.x)
  const track = (await slider.boundingBox())!
  await page.mouse.move(track.x + track.width - 10, track.y + track.height / 2)
  await page.mouse.down()
  await page.mouse.move(track.x + 10, track.y + track.height / 2, { steps: 7 })
  await expect(slider).toHaveAttribute('aria-valuetext', 'Low')
  await expect(trigger).toHaveAccessibleName(/thinking Max/)
  await page.mouse.up()
  await expect(trigger).toHaveAccessibleName(/thinking Low/)
  await dialog.getByRole('button', { name: 'Use profile default' }).click()
  await expect(slider).toHaveAttribute('aria-valuetext', 'Medium')
  await dialog.getByRole('option', { name: 'Claude Sonnet 5.5' }).click()
  await expect(slider).toHaveAttribute('aria-valuemax', '3')
  await dialog.getByRole('option', { name: 'Claude Haiku 5.5' }).click()
  await expect(slider).toHaveCount(0)
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  await expect(page.getByRole('textbox', { name: 'First message' })).toBeEmpty()
})

test.describe('Touch picker', () => {
  test.use({ hasTouch: true, viewport: { width: 390, height: 844 }, colorScheme: 'dark', reducedMotion: 'reduce' })
  test('shows the actual effort stops and keeps the sheet open after a tap', async ({ page }, info) => {
    await page.goto('/g/demo-work/sessions')
    await page.getByRole('button', { name: 'New session', exact: true }).tap()
    await page.getByRole('button', { name: /^Model for this session:/ }).tap()
    const panel = page.getByRole('dialog', { name: 'Model' })
    const slider = panel.getByRole('slider', { name: 'Effort' })
    await expect(slider).toHaveAttribute('aria-valuetext', 'Medium')
    await expect(panel.getByRole('combobox')).not.toBeFocused()
    await panel.screenshot({ path: info.outputPath('before-tap.png'), animations: 'disabled' })
    const box = (await slider.boundingBox())!
    expect(box.height).toBeGreaterThanOrEqual(44)
    await slider.tap({ position: { x: box.width - 16, y: box.height / 2 } })
    // The synthetic click after a touch must not land on a newly appeared Reset button.
    await expect(panel.getByRole('button', { name: 'Use profile default' })).toBeVisible()
    expect((await slider.boundingBox())!.y).toBe(box.y)
    await expect(slider).toHaveAttribute('aria-valuetext', 'Max')
    await panel.screenshot({ path: info.outputPath('after-tap.png'), animations: 'disabled' })
    await expect(panel).toBeInViewport({ ratio: 0.99 })
  })
})

for (const edge of ['left', 'right'] as const) {
  test(`provider menu clears the whole model panel at the ${edge} window edge`, async ({ page }) => {
    await page.setViewportSize({ width: 1080, height: 750 })
    await page.goto('/g/demo-work/sessions')
    // The new-session control opens from the start of the composer.
    // After the first demo message, the picker moves to the far end of the header.
    if (edge === 'right') {
      const first = page.getByRole('textbox', { name: 'First message' })
      await first.fill('A demo for the picker')
      await first.press('Enter')
    }
    await page.getByRole('button', { name: edge === 'right' ? /^Model and context:/ : /^Model for this session:/ }).click()
    const panel = page.getByRole('dialog', { name: 'Model and thinking' })
    const service = panel.getByRole('button', { name: 'Provider: Anthropic' })
    if (edge === 'left') await service.click()
    else await service.dispatchEvent('click', { detail: 0 })
    const menu = page.getByRole('menu', { name: 'Provider: Anthropic' })
    await expect(menu).toBeInViewport({ ratio: 0.99 })
    await expect.poll(async () => {
      const a = (await panel.boundingBox())!
      const b = (await menu.boundingBox())!
      return edge === 'left' ? b.x - a.x - a.width : a.x - b.x - b.width
    }).toBeGreaterThanOrEqual(5)
    await page.keyboard.press('Escape')
    await expect(menu).toBeHidden()
    await expect(panel).toBeVisible()
  })
}
