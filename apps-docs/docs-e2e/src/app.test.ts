import { expect, test } from '@vezham/config/playwright/test'

test.describe('docs', () => {
  test('loads the application document', async ({ page }) => {
    await page.goto('/')
    await expect(page).toHaveURL(/\/$/)
    await expect(page.locator('html')).toHaveAttribute('lang', 'en')
    await expect(page.locator('.vx-app')).toBeVisible()
  })

  test('loads an unmatched route', async ({ page }) => {
    await page.goto('/hello-world')

    await expect(page.locator('[data-vx-not-found-path]')).toHaveText(
      ': /hello-world'
    )
  })
})

test.describe('Ark', () => {
  const path = '/docs/apps/ark'
  const heading = 'A browser that feels like home.'

  test.beforeEach(async ({ page }) => {
    await page.goto(path)
    // vx-bot/NOTE: The prerendered tabs become keyboard navigable after hydration.
    await expect(page.getByRole('tab', { name: 'Iceland' })).toHaveAttribute(
      'tabindex',
      '0'
    )
  })

  test('links to the Mac release, features and docs', async ({ page }) => {
    await page.setViewportSize({ width: 1440, height: 900 })

    await expect(
      page.getByRole('heading', { level: 1, name: heading })
    ).toBeVisible()
    const releases = 'https://github.com/vezham/vx-ark/releases'
    const beta = page.getByRole('link', { name: /^v\d+\.\d+\.\d+ beta/ })
    const version = (await beta.innerText()).split(' ')[0].slice(1)
    await expect(beta).toHaveAttribute('href', `${releases}/tag/v${version}`)
    const downloads = page.getByRole('link', { name: 'Download for Mac' })
    await expect(downloads).toHaveCount(2)
    for (const link of await downloads.all()) {
      await expect(link).toHaveAttribute(
        'href',
        `${releases}/download/v${version}/Ark-${version}.dmg`
      )
    }

    const header = page.locator('header')
    await expect(header.getByRole('link', { name: 'Docs' })).toHaveAttribute(
      'href',
      '/docs/ark'
    )
    await header.getByRole('link', { name: 'Features' }).click()
    await expect(page).toHaveURL(/\/docs\/apps\/ark#features$/)
    await expect(page.locator('#features')).toBeInViewport()
    const tour = page.locator('#features')
    const checkScreenshot = async (name: string) => {
      const preview = tour.getByRole('tabpanel', { name }).getByRole('img')
      await expect(preview).toBeVisible()
      await preview.evaluate(image => image.decode())
    }
    await checkScreenshot('Split View')
    for (const name of ['Spaces', 'Glance']) {
      await tour.getByRole('tab', { name }).click()
      await checkScreenshot(name)
    }
    await expect(tour.getByText(/Shift-click a link/)).toBeVisible()
  })

  test('switches tabs in the browser preview', async ({ page }) => {
    await page.setViewportSize({ width: 1440, height: 900 })
    const preview = page.getByRole('tablist', { name: 'Ark preview' })
    const iceland = preview.getByRole('tab', { name: 'Iceland' })
    const itinerary = preview.getByRole('tab', { name: 'Itinerary' })

    await expect(iceland).toHaveAttribute('aria-selected', 'true')
    await expect(
      preview.getByRole('tab', { name: 'Field notes' })
    ).toBeVisible()
    await itinerary.click()
    await expect(itinerary).toHaveAttribute('aria-selected', 'true')
    await expect(iceland).toHaveAttribute('aria-selected', 'false')
    await expect(page.getByText('South coast itinerary')).toBeVisible()
  })

  test('fits a phone without horizontal scrolling', async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 812 })
    await expect(
      page.getByRole('heading', { level: 1, name: heading })
    ).toBeVisible()
    const overflow = await page
      .locator('html')
      .evaluate(root => root.scrollWidth - root.clientWidth)
    expect(overflow).toBeLessThanOrEqual(0)

    await page.getByRole('button', { name: 'Menu' }).click()
    await page.getByRole('link', { name: 'Platforms' }).click()
    await expect(page.locator('#platforms')).toBeInViewport()
    await page.getByRole('button', { name: /bring my tabs/ }).click()
    await expect(
      page.getByRole('link', { name: 'Compare Arc and Ark' })
    ).toHaveAttribute('href', '/docs/ark/comparison')
  })
})
