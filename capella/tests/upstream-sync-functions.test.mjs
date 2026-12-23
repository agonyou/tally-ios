import assert from 'node:assert/strict'
import { test } from 'node:test'

import { load, refused } from './harness.mjs'

const counts = load('counts-sync-function.js')
const catalog = load('catalog-sync-function.js')
const locations = load('locations-sync-function.js')
// A manager: the admin role, and the admin channel the role's access grants.
const MANAGER = { roles: ['admin'], channels: ['admin'] }
const CREW_A = { channels: ['crew-a'] }
const CREW_B = { channels: ['crew-b'] }

const COUNT = {
  type: 'count',
  team: 'crew-a',
  item_name: 'Blue storage bin',
  count: 30,
  location: { site: 'Location X', rack: 'A', shelf: 'S2', bin: 'B15' },
  captured_by: 'a1b2c3d4',
  captured_at: '2026-10-28T09:12:40.120Z',
}
const ITEM = {
  type: 'catalog_item',
  team: 'crew-a',
  code: { type: 'upc', value: '012345678905' },
  name: 'Paper towels 6pk',
}
const LOCATION = { type: 'location', location: { site: 'Location X', rack: 'A' } }

test("a crew member writes the team's counts; another crew cannot", () => {
  assert.deepEqual(counts(COUNT, null, CREW_A), ['crew-a', 'admin'])
  assert.deepEqual(counts({ ...COUNT, count: 28 }, COUNT, CREW_A), ['crew-a', 'admin'])
  assert.match(refused(counts, COUNT, null, CREW_B), /no access/)
})

test('changing a count into another type no longer slips past the rules', () => {
  assert.match(refused(counts, { ...COUNT, type: 'x' }, COUNT, CREW_B), /only counts/)
  assert.match(refused(counts, { team: 'crew-b' }, null, CREW_B), /only counts/)
  assert.match(refused(counts, COUNT, { type: 'x', team: 'crew-a' }, CREW_A), /cannot become/)
})

test('who and when a count was captured cannot change; re-teaming needs a manager', () => {
  assert.match(refused(counts, { ...COUNT, captured_by: 'other' }, COUNT, CREW_A), /captured_by/)
  assert.match(refused(counts, { ...COUNT, team: 'crew-b' }, COUNT, CREW_A), /role admin/)
  assert.deepEqual(counts({ ...COUNT, team: 'crew-b' }, COUNT, MANAGER), ['crew-b', 'admin'])
})

test('a count can be deleted by its team, not by another team', () => {
  assert.deepEqual(counts({ _deleted: true }, COUNT, CREW_A), [])
  assert.match(refused(counts, { _deleted: true }, COUNT, CREW_B), /no access/)
  assert.match(refused(counts, { _deleted: true }, { type: 'x' }, MANAGER), /not a count/)
})

test('catalog items follow the same team rules and fail closed', () => {
  assert.deepEqual(catalog(ITEM, null, CREW_A), ['crew-a', 'admin'])
  assert.match(refused(catalog, ITEM, null, CREW_B), /no access/)
  assert.match(refused(catalog, { ...ITEM, type: 'x' }, ITEM, CREW_B), /only catalog/)
  assert.match(refused(catalog, { ...ITEM, code: { type: 'upc' } }, null, CREW_A), /code/)
})

test('only a manager writes locations, and only locations', () => {
  assert.deepEqual(locations(LOCATION, null, MANAGER), ['stores', 'admin'])
  assert.match(refused(locations, LOCATION, null, CREW_A), /role admin/)
  assert.match(refused(locations, { type: 'x' }, LOCATION, CREW_A), /role admin/)
  assert.match(refused(locations, { type: 'x' }, LOCATION, MANAGER), /only locations/)
})
