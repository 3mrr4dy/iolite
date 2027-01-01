/** Apps, one click from either sidebar: what a Bot has, what it could have, and adding one, in the demo only. */
import { expect, test } from '@playwright/test'

for (const path of ['c/ops', 'sessions']) {
  test(`opens in one click over ${path}, and closes back to it`, async ({ page }) => {
    await page.goto(`/g/demo-work/${path}`)
    await page.getByRole('button', { name: 'Apps', exact: true }).click()
    await expect(page).toHaveURL(/\/settings\/connections$/)
    await expect(page.getByRole('heading', { name: 'Your apps', exact: true })).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Discover', exact: true })).toBeVisible()
    await page.getByRole('button', { name: 'Close Settings' }).click()
    await expect(page).toHaveURL(new RegExp(`/g/demo-work/${path}`))
  })
}

test('finds an app in Arabic, asks no other site for its icon, and opens a catalog app to add', async ({ page, baseURL }) => {
  const elsewhere: string[] = []
  page.on('request', (request) => {
    if (/^https?:/.test(request.url()) && new URL(request.url()).origin !== new URL(baseURL!).origin) elsewhere.push(request.url())
  })
  await page.goto('/settings/connections?bot=atlas')
  const search = page.getByRole('searchbox', { name: 'Search apps' })
  await search.fill('جيميل')
  await expect(page.getByRole('button', { name: 'Connect Gmail', exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Connect Slack', exact: true })).toHaveCount(0)
  await search.fill('brave')
  await page.getByRole('button', { name: 'Add Brave Search', exact: true }).click()
  const sheet = page.getByRole('dialog', { name: 'New App' })
  await expect(sheet.getByLabel('Brave Search API key')).toBeVisible()
  await expect(sheet.getByRole('button', { name: 'Add', exact: true })).toBeDisabled()
  expect(elsewhere).toEqual([])
})

for (const width of [390, 1280]) {
  test(`keeps the right calendar accounts through reconnect, add and remove at ${width}px`, async ({ page, baseURL }) => {
    await page.setViewportSize({ width, height: 820 })
    const elsewhere: string[] = []
    await page.route('**/*', (route) => {
      const url = new URL(route.request().url())
      if (!/^https?:$/.test(url.protocol) || url.origin === new URL(baseURL!).origin) return route.continue()
      elsewhere.push(url.origin)
      return route.abort()
    })
    await page.goto('/settings/connections?bot=atlas')
    await page.getByText('Google Calendar', { exact: true }).first().click()
    const sheet = page.getByRole('dialog', { name: 'Google Calendar', exact: true })
    const button = (name: string) => sheet.getByRole('button', { name, exact: true })
    await expect(button('Change the sign-in of personal')).toBeVisible()
    await button('Sign in again to work').click()
    await expect(button('Change the sign-in of work')).toBeVisible()
    await button('Add Another Account…').click()
    const name = sheet.getByLabel('Name for the new Google Calendar account')
    await name.fill('Work')
    await expect(button('Sign In')).toBeDisabled()
    await name.fill('Client A')
    await expect(name).toHaveValue('client-a')
    await name.press('Enter')
    await expect(button('Disconnect client-a')).toBeVisible()
    await expect(sheet).toContainText('Accounts · 3')
    expect(await sheet.evaluate((el) => el.scrollWidth - el.clientWidth)).toBeLessThanOrEqual(1)
    await button('Disconnect client-a').click()
    const question = page.getByRole('alertdialog', { name: 'Disconnect client-a?' })
    await question.getByRole('button', { name: 'Disconnect', exact: true }).click()
    await expect(button('Disconnect client-a')).toHaveCount(0)
    await expect(sheet).toContainText('Accounts · 2')
    await expect(button('Change the sign-in of personal')).toBeVisible()
    await expect(button('Change the sign-in of work')).toBeVisible()
    expect(elsewhere).toEqual([])
  })
}
