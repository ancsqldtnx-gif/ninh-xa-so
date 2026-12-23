import test from 'node:test'
import assert from 'node:assert/strict'
import { demoReports, demoAnnouncements } from '../src/demo-fixtures.ts'

test('demo reports cover all five workflow states and synthetic identifiers', () => {
  assert.equal(demoReports.length, 12)
  assert.deepEqual(new Set(demoReports.map(item => item.status)), new Set(['received', 'verifying', 'processing', 'resolved', 'transferred']))
  assert.ok(demoReports.every(item => item.code.startsWith('DEMO-NXS-') && item.description.includes('giả lập')))
  assert.ok(demoReports.some(item => item.contact === 'KHÔNG CÓ'))
})

test('demo announcements include draft and published examples only', () => {
  assert.equal(demoAnnouncements.length, 6)
  assert.deepEqual(new Set(demoAnnouncements.map(item => item.status)), new Set(['draft', 'published']))
  assert.ok(demoAnnouncements.every(item => item.title.toLowerCase().includes('giả lập')))
})

test('demo workbench remains disconnected from remote persistence and APIs', async () => {
  const { readFile } = await import('node:fs/promises')
  const source = await readFile(new URL('../src/DemoWorkbench.tsx', import.meta.url), 'utf8')
  assert.doesNotMatch(source, /from\s+['\"][^'\"]*supabase|supabase\s*\.|fetch\s*\(|localStorage|sessionStorage|indexedDB|XMLHttpRequest/i)
  assert.match(source, /MÔ PHỎNG ĐỘC LẬP/)
  assert.match(source, /CHẾ ĐỘ DEMO/)
})
