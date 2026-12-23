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
