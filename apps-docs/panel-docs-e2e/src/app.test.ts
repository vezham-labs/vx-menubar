import { expect, test } from '@vezham/config/playwright/test'

test.describe('Panel user guide', () => {
  test('navigates from the topic grid to each chapter', async ({ page }) => {
    await page.goto('/')
    const topics = page
      .getByRole('navigation', { name: 'Guides' })
      .getByRole('link')
    await expect(topics).toHaveCount(6)
    for (const link of await topics.all()) {
      const title = await link.locator('strong').innerText()
      await link.click()
      await expect(
        page.getByRole('heading', { name: title, level: 1 })
      ).toBeVisible()
      await page.goBack()
    }
  })

  test('includes pairing instructions in search and text exports', async ({
    request
  }) => {
    for (const path of ['/api/search', '/llms-full.txt', '/docs/link.md']) {
      const response = await request.get(path)
      expect(response.ok()).toBeTruthy()
      expect(await response.text()).toContain('Create pairing key')
    }
  })
})
