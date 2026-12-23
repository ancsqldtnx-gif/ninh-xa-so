import { chromium } from 'playwright'

const origin = process.env.STAGING_ORIGIN || 'https://ninh-xa-so-staging.ancsqldtnx.workers.dev'
const browser = await chromium.launch({ headless: true })

async function openAndCheck(width, height, mobile, screenshotPath) {
  const context = await browser.newContext({
    viewport: { width, height },
    isMobile: mobile,
    hasTouch: mobile,
  })
  const page = await context.newPage()
  const pageErrors = []
  page.on('pageerror', error => pageErrors.push(error.message))
  const response = await page.goto(origin, { waitUntil: 'networkidle', timeout: 60000 })
  if (!response || response.status() !== 200) throw new Error(`Staging page returned HTTP ${response?.status() ?? 'no response'}`)
  await page.locator('main').waitFor({ state: 'visible' })
  await page.getByRole('heading', { name: 'Gửi thông tin phản ánh' }).waitFor({ state: 'visible' })

  const layout = await page.evaluate(() => ({
    viewport: window.innerWidth,
    document: document.documentElement.scrollWidth,
  }))
  if (layout.document > layout.viewport + 2) {
    throw new Error(`Horizontal overflow at ${width}px viewport: document ${layout.document}px`)
  }

  if (!mobile) {
    await page.locator('input[name="location"]').fill('STAGING E2E - vị trí giả lập, không phải địa điểm thật')
    await page.locator('textarea[name="description"]').fill(
      'STAGING E2E SYNTHETIC ONLY. Nội dung giả lập để kiểm tra luồng tiếp nhận, cấp mã và tra cứu tiến trình; không phải phản ánh thực tế.'
    )
    page.once('dialog', dialog => dialog.accept())
    await page.locator('form').getByRole('button', { name: 'Gửi phản ánh' }).click()
    await page.locator('.success-state').waitFor({ state: 'visible', timeout: 30000 })
    const codes = await page.locator('.code-box').allInnerTexts()
    if (codes.length < 2 || !codes[0].startsWith('NXS-') || !codes[1]) {
      throw new Error('Synthetic submission did not return both lookup credentials')
    }

    await page.getByRole('tab', { name: 'Tra cứu' }).click()
    await page.locator('input[placeholder="Ví dụ: NXS-..."]').fill(codes[0])
    await page.locator('input[type="password"]').fill(codes[1])
    await page.getByRole('button', { name: 'Tra cứu trạng thái' }).click()
    await page.locator('.lookup-result').waitFor({ state: 'visible', timeout: 30000 })
    const timeline = await page.locator('.citizen-timeline').innerText()
    if (!timeline.includes('Đã tiếp nhận phản ánh')) {
      throw new Error('Citizen timeline did not return the synthetic intake milestone')
    }
  }

  if (pageErrors.length) throw new Error(`Browser runtime errors: ${pageErrors.join(' | ')}`)
  await page.screenshot({ path: screenshotPath, fullPage: true })
  await context.close()
  process.stdout.write(`PASS ${mobile ? 'mobile' : 'desktop'} ${width}x${height}; no horizontal overflow or page errors\n`)
}

try {
  await openAndCheck(1440, 1000, false, '/tmp/ninh-xa-staging-desktop.png')
  await openAndCheck(390, 844, true, '/tmp/ninh-xa-staging-mobile.png')
} finally {
  await browser.close()
}
