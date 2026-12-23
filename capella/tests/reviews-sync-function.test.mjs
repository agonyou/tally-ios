import assert from 'node:assert/strict'
import { test } from 'node:test'

import { load, refused } from './harness.mjs'

const reviews = load('reviews-sync-function.js')
// Nomad's write, imported by App Services.
const IMPORT = { imported: true }
const MANAGER = { roles: ['admin'], channels: ['admin'] }
const CREW = { channels: ['crew-a'] }

const REVIEW = {
  type: 'review',
  kind: 'reconciliation',
  team: 'crew-a',
  site: 'Location X',
  day: '2026-10-28',
  status: 'proposed',
  resolutions: [],
}

test("a review Nomad saved reaches the team's channel and the manager's", () => {
  assert.deepEqual(reviews(REVIEW, null, IMPORT), ['crew-a', 'admin'])
})

test('a phone cannot write or change a review', () => {
  assert.match(refused(reviews, REVIEW, null, CREW), /role admin/)
  const edited = { ...REVIEW, resolutions: [{ proposed_count: 999 }] }
  assert.match(refused(reviews, edited, REVIEW, CREW), /role admin/)
  // The admin channel alone is not the admin role.
  assert.match(refused(reviews, edited, REVIEW, { channels: ['crew-a', 'admin'] }), /role admin/)
})

test('anything that is not a review is refused, even from an import', () => {
  assert.match(refused(reviews, { type: 'count', team: 'crew-a' }, null, IMPORT), /only reviews/)
  assert.match(refused(reviews, { team: 'crew-a' }, null, IMPORT), /only reviews/)
})

test('a review cannot be turned into something else, or something else into a review', () => {
  assert.match(refused(reviews, { ...REVIEW, type: 'x' }, REVIEW, IMPORT), /only reviews/)
  assert.match(refused(reviews, REVIEW, { type: 'x', team: 'crew-a' }, IMPORT), /cannot become/)
})

test('a review must say whose it is, what it is and for which day', () => {
  assert.match(refused(reviews, { ...REVIEW, team: '' }, null, IMPORT), /team/)
  assert.match(refused(reviews, { ...REVIEW, kind: 'other' }, null, IMPORT), /kind/)
  assert.match(refused(reviews, { ...REVIEW, day: undefined }, null, IMPORT), /day/)
})

test('only a manager, or a deletion in the bucket, removes a review', () => {
  assert.deepEqual(reviews({ _deleted: true }, REVIEW, MANAGER), [])
  assert.deepEqual(reviews({ _deleted: true }, REVIEW, IMPORT), [])
  assert.match(refused(reviews, { _deleted: true }, REVIEW, CREW), /role admin/)
  assert.match(refused(reviews, { _deleted: true }, { type: 'x' }, IMPORT), /not a review/)
})
