import { expect, test } from '@playwright/test'

for (const mode of ['light', 'dark'] as const) {
  for (const width of [390, 1250]) {
    test(`primary assistant and independent chats at ${width} in ${mode}`, async ({ page }, info) => {
      await page.setViewportSize({ width, height: 820 })
      await page.emulateMedia({ colorScheme: mode, reducedMotion: 'reduce' })
      await page.goto('/g/demo-home/c/default')
      const main = page.getByRole('main')
      const mark = main.locator('[data-io-state]').first()
      await expect(mark).toBeVisible()
      // The Home fixture deliberately leaves its default Bot with an HTTP 529.
      await expect(main.getByRole('button', { name: 'Try Again', exact: true })).toBeVisible()
      await expect(mark).toHaveAttribute('data-io-state', 'failed')
      await main.getByRole('button', { name: 'Try Again', exact: true }).click()
      await expect(mark).not.toHaveAttribute('data-io-state', 'failed')
      await main.getByRole('textbox').fill('راجع الطلب رقم 42 على example.com')
      await expect(main.getByRole('textbox')).toHaveCSS('direction', 'rtl')
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(width)
      await page.screenshot({ path: info.outputPath(`assistant-${width}-${mode}.png`) })

      await page.goto('/g/demo-home/c/pantry')
      await expect(page.getByRole('main', { name: 'Pantry' })).toBeVisible()
      await expect(main.locator('[data-io-state]')).toHaveCount(0)
      if (width < 800) return

      const switcher = page.getByRole('group', { name: 'Conversation mode' })
      await switcher.getByRole('button', { name: 'Sessions', exact: true }).click()
      await page.getByRole('button', { name: 'New session', exact: true }).first().click()
      await expect(main.getByRole('textbox', { name: 'First message' })).toBeEditable()
      await expect(main.locator('[data-io-state]')).toHaveCount(0)
      await page.screenshot({ path: info.outputPath(`session-${width}-${mode}.png`) })
    })
  }
}
