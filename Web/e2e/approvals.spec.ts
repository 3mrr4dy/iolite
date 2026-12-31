/** Approvals in demo mode: More on a card, a lasting allow's question, and the settings from a chat, a session and Settings. */
import { expect, type Page, test } from '@playwright/test'

test.use({ viewport: { width: 1280, height: 800 }, reducedMotion: 'reduce' })

const sheet = (page: Page) => page.getByRole('dialog', { name: 'Approvals', exact: true })

test('opens approvals from the Bot name on a wide screen', async ({ page }) => {
  await page.goto('/g/demo-work/c/tutor')
  await page.locator('.chat-header button').filter({ hasText: 'Tutor' }).first().click({ button: 'right' })
  await page.getByRole('menuitem', { name: 'Approvals…' }).click()
  await expect(sheet(page).getByRole('radio', { name: 'Ask as usual' })).toBeChecked()
})

test('asks before an Always allow, and keeps the card when you say no', async ({ page }) => {
  await page.goto('/g/demo-work/c/forge')
  const card = page.getByRole('region', { name: /^Forge wants to read and change a folder/ })
  await page.getByRole('region', { name: /^Forge wants to run a command/ }).getByRole('button', { name: 'Allow once' }).click()
  await card.getByRole('button', { name: 'More' }).click()
  await page.getByRole('menuitem', { name: /^Always allow/ }).click()
  const question = page.getByRole('alertdialog', { name: 'Always allow this?' })
  await expect(question).toContainText('~/Projects/launch-site')
  await question.getByRole('button', { name: 'Cancel' }).click()
  await expect(question).toBeHidden()
  await expect(card).toBeVisible()
  await card.getByRole('button', { name: 'More' }).click()
  await page.getByRole('menuitem', { name: /^Always allow/ }).click()
  await question.getByRole('button', { name: 'Always Allow' }).click()
  await expect(card).toHaveCount(0)
})

test('lets one chat run without asking, from its card, and asks again at once', async ({ page }) => {
  await page.goto('/g/demo-work/c/forge')
  await page.getByRole('region', { name: /^Forge wants to run a command/ }).getByRole('button', { name: 'More' }).click()
  await page.getByRole('menuitem', { name: 'Approval Settings…' }).click()
  const chat = sheet(page).getByRole('radiogroup', { name: 'Asking in This Chat' })
  const asks = chat.getByRole('radio', { name: 'Ask as usual' })
  const runs = chat.getByRole('radio', { name: 'Run without asking' })
  await expect(asks).toBeChecked()

  await runs.click()
  const question = page.getByRole('alertdialog', { name: 'Run everything in this chat without asking?' })
  await question.getByRole('button', { name: 'Cancel' }).click()
  await expect(asks).toBeChecked()
  await runs.click()
  await question.getByRole('button', { name: 'Run Without Asking' }).click()
  await expect(runs).toBeChecked()
  // Only this chat's: the Bot's own setting stays.
  await expect(sheet(page).getByRole('radio', { name: 'Always ask' })).toBeChecked()
  await sheet(page).getByRole('button', { name: 'Done' }).click()

  // The header stays clear. The menu shows the active mode and leads back.
  const tag = page.getByRole('button', { name: 'Forge isn’t asking in this chat' })
  await expect(tag).toHaveCount(0)
  await page.locator('.chat-header button').filter({ hasText: 'Forge' }).first().click({ button: 'right' })
  await page.getByRole('menuitem', { name: /Approvals….*Not asking in this chat/ }).click()
  await asks.click()
  await expect(asks).toBeChecked()
  await sheet(page).getByRole('button', { name: 'Done' }).click()
  await expect(sheet(page)).toBeHidden()
  await expect(tag).toHaveCount(0)
})

test('changes a Bot’s setting and removes a saved rule in Settings', async ({ page }) => {
  await page.goto('/settings/bots?bot=forge&section=approvals')
  const modes = page.getByRole('radiogroup', { name: 'How Often Forge Asks' })
  await modes.getByRole('radio', { name: 'Smart' }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Use Smart' }).click()
  await expect(modes.getByRole('radio', { name: 'Smart' })).toBeChecked()
  await modes.getByRole('radio', { name: 'Always ask' }).click()
  await expect(modes.getByRole('radio', { name: 'Always ask' })).toBeChecked()

  const remove = page.getByRole('button', { name: 'Remove “docker compose up -d”' })
  await remove.click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Remove Rule' }).click()
  await expect(remove).toHaveCount(0)
})

test('shows the mode only in the session actions menu', async ({ page }) => {
  await page.goto('/g/demo-work/c/ops')
  await page.getByRole('group', { name: 'Conversation mode' }).getByRole('button', { name: 'Sessions', exact: true }).click()
  const main = page.getByRole('main')
  await main.getByRole('textbox', { name: 'First message' }).fill('Plan the release')
  await page.keyboard.press('Enter')
  await main.getByRole('button', { name: /^Session actions for / }).click()
  await page.getByRole('menuitem', { name: 'Approvals…' }).click()
  await sheet(page).getByRole('radio', { name: 'Run without asking' }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Run Without Asking' }).click()
  await sheet(page).getByRole('button', { name: 'Done' }).click()
  await expect(main.getByRole('button', { name: /isn’t asking/ })).toHaveCount(0)
  await main.getByRole('button', { name: /^Session actions for / }).click()
  await page.getByRole('menuitem', { name: /Approvals….*Not asking in this chat/ }).click()
  await sheet(page).getByRole('radio', { name: 'Ask as usual' }).click()
  await sheet(page).getByRole('button', { name: 'Done' }).click()
  await expect(main.getByRole('button', { name: /isn’t asking/ })).toHaveCount(0)
})

test('shows the mode under More on a phone', async ({ page }) => {
  await page.setViewportSize({ width: 320, height: 700 })
  await page.goto('/g/demo-work/c/forge')
  await expect(page.getByRole('heading', { name: 'Forge', level: 1 })).toBeVisible()
  await expect(page.getByRole('button', { name: /isn’t asking/ })).toHaveCount(0)
  await page.getByRole('button', { name: 'More', exact: true }).first().click()
  await page.getByRole('menuitem', { name: 'Approvals…' }).click()
  await sheet(page).getByRole('radio', { name: 'Never ask' }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Never Ask' }).click()
  await sheet(page).getByRole('button', { name: 'Done' }).click()
  await expect(page.getByRole('button', { name: /isn’t asking/ })).toHaveCount(0)
  await page.getByRole('button', { name: 'More', exact: true }).first().click()
  await expect(page.getByRole('menuitem', { name: /Approvals….*Not asking in any chat/ })).toBeVisible()
})

test.describe('narrow phone in dark, right to left', () => {
  test.use({ viewport: { width: 320, height: 700 }, colorScheme: 'dark' })

  test('fits', async ({ page }) => {
    await page.goto('/settings/bots?bot=forge&section=approvals')
    await expect(page.getByRole('radiogroup', { name: 'How Often Forge Asks' })).toBeVisible()
    await page.evaluate(() => document.documentElement.setAttribute('dir', 'rtl'))
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  })
})
