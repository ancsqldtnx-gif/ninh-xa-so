import { chromium } from 'playwright'

const origin = process.env.STAGING_ORIGIN || 'https://ninh-xa-so-staging.ancsqldtnx.workers.dev'
const browser = await chromium.launch({ headless: true })

async function openAndCheck(width, height, mobile, screenshotPath) {
  const context = await browser.newContext({ viewport: { width, height }, isMobile: mobile, hasTouch: mobile })
  const page = await context.newPage()
  const pageErrors = []
  page.on('pageerror', error => pageErrors.push(error.message))
  const response = await page.goto(origin, { waitUntil: 'networkidle', timeout: 60000 })
  if (!response || response.status() !== 200) throw new Error(`Staging page returned HTTP ${response?.status() ?? 'no response'}`)
  await page.locator('main').waitFor({ state: 'visible' })
  await page.getByRole('heading', { name: 'Gửi thông tin phản ánh' }).waitFor({ state: 'visible' })

  const layout = await page.evaluate(() => ({ viewport: window.innerWidth, document: document.documentElement.scrollWidth }))
  if (layout.document > layout.viewport + 2) throw new Error(`Horizontal overflow at ${width}px viewport: document ${layout.document}px`)

  if (!mobile) {
    await page.locator('input[name="location"]').fill('Khu vực giả lập, không phải địa chỉ thật')
    await page.locator('textarea[name="description"]').fill('STAGING E2E SYNTHETIC ONLY. Nội dung giả lập để kiểm tra luồng tiếp nhận, cấp mã và tra cứu tiến trình; không phải phản ánh thực tế.')
    await page.locator('form').getByRole('button', { name: 'Gửi phản ánh' }).click()
    await page.locator('.demo-issued').waitFor({ state: 'visible', timeout: 15000 })
    const code = (await page.locator('.demo-issued-code').innerText()).trim()
    const secret = (await page.locator('.demo-issued-secret').innerText()).trim()
    if (!code.startsWith('NXS-DEMO-') || !secret.startsWith('NX-')) throw new Error('Demo intake did not return synthetic lookup credentials')

    await page.getByRole('button', { name: 'Tra cứu hồ sơ vừa tạo' }).click()
    await page.locator('input[placeholder="NXS-DEMO-001"]').fill(code)
    await page.locator('input[placeholder="Mã bí mật được cấp"]').fill(secret)
    await page.getByRole('button', { name: 'Tra cứu trạng thái' }).click()
    await page.locator('.lookup-result').waitFor({ state: 'visible', timeout: 10000 })
    if (!(await page.locator('.citizen-timeline').innerText()).includes('Đã tiếp nhận phản ánh')) throw new Error('Citizen timeline missed the synthetic intake event')

    await page.getByRole('tab', { name: 'Quản trị demo' }).click()
    await page.getByRole('button', { name: 'Đăng nhập demo' }).click()
    await page.getByRole('heading', { name: 'Quản lý tiếp nhận và xử lý phản ánh' }).waitFor()
    await page.getByRole('heading', { name: 'Phân công xử lý' }).waitFor()
    await page.locator('.case-form-grid select').first().selectOption({ label: 'Nguyễn Văn An' })
    await page.getByRole('button', { name: 'Lưu phân công' }).click()
    await page.getByText('Đã phân công trong dữ liệu demo.').waitFor()
    await page.locator('.case-detail-column').getByRole('heading', { name: 'Nhật ký xử lý' }).waitFor()
  }

  if (pageErrors.length) throw new Error(`Browser runtime errors: ${pageErrors.join(' | ')}`)
  await page.screenshot({ path: screenshotPath, fullPage: true })
  await context.close()
  process.stdout.write(`PASS ${mobile ? 'mobile' : 'desktop'} ${width}x${height}; no horizontal overflow or page errors${mobile ? '' : ', intake, lookup and assignment tested'}\n`)
}

try {
  await openAndCheck(1440, 1000, false, '/tmp/ninh-xa-staging-desktop.png')
  await openAndCheck(390, 844, true, '/tmp/ninh-xa-staging-mobile.png')
} finally {
  await browser.close()
}
