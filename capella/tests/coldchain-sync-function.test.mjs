import assert from 'node:assert/strict'
import { test } from 'node:test'

import { load, refused } from './harness.mjs'

const coldchain = load('coldchain-sync-function.js')

const BOB = { name: 'bob', channels: ['bob', 'crew-a', 'store-001'] }
const MARCUS = { name: 'marcus', roles: ['driver'], channels: ['truck-TRK-101'] }
const OTHER_DRIVER = { name: 'dana', roles: ['driver'], channels: ['truck-TRK-104'] }
const MANAGER = { name: 'manager', roles: ['admin'], channels: ['admin'] }
const STORE_2 = { name: 'sam', channels: ['store-002'] }

const base = {
  type: 'cold_chain_event',
  case_id: 'coldchain::TRK-101::2026-11-05::store-001',
  alert_id: 'coldchain::2026-11-05',
  truck_id: 'TRK-101',
  store_id: 'store-001',
}
const request = { ...base, kind: 'request', by: 'bob', at: '2026-11-05T22:42:00.000Z', note: 'Please confirm the reefer.' }
const reply = { ...base, kind: 'reply', by: 'marcus', at: '2026-11-05T22:55:00.000Z', reefer_temp_f: 38, note: 'Door seal checked.' }
const escalate = { ...base, kind: 'escalate', by: 'bob', at: '2026-11-05T23:00:00.000Z', note: 'Driver reports 38 F.' }
const share = { ...base, kind: 'share', by: 'bob', at: '2026-11-05T23:01:00.000Z', channel: 'messages' }
const ack = { ...base, kind: 'ack', by: 'manager', at: '2026-11-05T23:05:00.000Z' }
const ROUTE = ['store-001', 'truck-TRK-101', 'admin']

test('each event reaches the store, the truck driver and the manager', () => {
  assert.deepEqual(coldchain(request, null, BOB), ROUTE)
  assert.deepEqual(coldchain(reply, null, MARCUS), ROUTE)
  assert.deepEqual(coldchain(escalate, null, BOB), ROUTE)
  assert.deepEqual(coldchain(share, null, BOB), ROUTE)
  assert.deepEqual(coldchain(ack, null, MANAGER), ROUTE)
})

test('nobody signs an event as someone else', () => {
  refused(coldchain, { ...request, by: 'manager' }, null, BOB)
  refused(coldchain, { ...reply, by: 'marcus' }, null, OTHER_DRIVER)
  refused(coldchain, { ...ack, by: 'manager' }, null, BOB)
})

test('only the driver of that truck replies, with a reading', () => {
  refused(coldchain, { ...reply, by: 'bob' }, null, BOB)
  refused(coldchain, { ...reply, by: 'dana' }, null, OTHER_DRIVER)
  refused(coldchain, { ...reply, reefer_temp_f: '38' }, null, MARCUS)
  const { reefer_temp_f, ...noReading } = reply
  refused(coldchain, noReading, null, MARCUS)
})

test('only the store crew (or the manager) asks, escalates and shares; only the manager acknowledges', () => {
  refused(coldchain, { ...request, by: 'sam' }, null, STORE_2)
  refused(coldchain, { ...request, by: 'marcus' }, null, MARCUS)
  assert.deepEqual(coldchain({ ...request, by: 'manager' }, null, MANAGER), ROUTE)
  refused(coldchain, { ...share, channel: 'fax' }, null, BOB)
  refused(coldchain, { ...ack, by: 'marcus' }, null, MARCUS)
})

test('a logged event never changes, and only an admin deletes one', () => {
  refused(coldchain, { ...request, note: 'edited' }, request, BOB)
  refused(coldchain, { _deleted: true }, request, BOB)
  assert.doesNotThrow(() => coldchain({ _deleted: true }, request, MANAGER))
})

test('anything else is refused', () => {
  refused(coldchain, { ...request, type: 'count' }, null, BOB)
  refused(coldchain, { ...request, kind: 'call' }, null, BOB)
  refused(coldchain, { ...request, case_id: 'coldchain::TRK-104::2026-11-05::store-001' }, null, BOB)
  const { at, ...noTime } = request
  refused(coldchain, noTime, null, BOB)
})

test('a driver reaches only their own truck and its cold-chain requests, no store data', () => {
  const IMPORT = { imported: true }
  // Marcus's grants: channel truck-TRK-101 (on coldchain and trucks), role driver, nothing else.
  const reaches = (channels) => channels.some((c) => MARCUS.channels.includes(c) || c === '!')
  const store = [
    load('catalog-sync-function.js')({ sku: 'SKU-1', name: 'Milk', code: { type: 'upc', value: '010000100013' } }, null, IMPORT),
    load('locations-sync-function.js')({ type: 'location', location: { rack: 'Aisle 1' } }, null, IMPORT),
    load('counts-sync-function.js')({ store_id: 'store-001', sku: 'SKU-1', item_name: 'Milk', stock_quantity: 4 }, null, IMPORT),
    load('shipments-sync-function.js')({ type: 'shipment', shipment_id: 'S1', destination: { store_id: 'store-001' } }, null, IMPORT),
    load('proposals-sync-function.js')({ type: 'proposal', kind: 'cold_chain_alert', day: '2026-11-05', alerts: [] }, null, IMPORT),
    load('proposals-sync-function.js')({ type: 'proposal', kind: 'purchase_order', store_id: 'store-001', day: '2026-11-05' }, null, IMPORT),
    load('trucks-sync-function.js')({ type: 'truck', truck_id: 'TRK-104' }, null, IMPORT),
  ]
  for (const channels of store) assert.equal(reaches(channels), false, `a driver reaches ${channels}`)
  assert.equal(reaches(load('trucks-sync-function.js')({ type: 'truck', truck_id: 'TRK-101' }, null, IMPORT)), true)
  assert.equal(reaches(coldchain(request, null, BOB)), true)
  const otherTruck = { ...request, truck_id: 'TRK-104', case_id: 'coldchain::TRK-104::2026-11-05::store-001' }
  assert.equal(reaches(coldchain(otherTruck, null, BOB)), false)
})

// Store case follow-up on a refrigeration alert's real excursion (type refrig_event).
const caseBase = {
  type: 'refrig_event',
  case_id: 'refrig::store-001::CH-03::2026-11-11',
  alert_id: 'refrig::store-001::2026-11-11',
  store_id: 'store-001',
  device_id: 'CH-03',
}
const reading = { ...caseBase, kind: 'reading', by: 'bob', at: '2026-11-11T17:30:00.000Z', product_temp_f: 43.5 }
const moved = { ...caseBase, kind: 'moved', by: 'bob', at: '2026-11-11T17:35:00.000Z', note: 'Dairy to the walk-in.' }
const service = { ...caseBase, kind: 'service', by: 'bob', at: '2026-11-11T17:40:00.000Z', note: 'Ticket 4471' }
const caseEscalate = { ...caseBase, kind: 'escalate', by: 'bob', at: '2026-11-11T17:45:00.000Z' }
const caseShare = { ...caseBase, kind: 'share', by: 'bob', at: '2026-11-11T17:46:00.000Z', channel: 'mail' }
const caseAck = { ...caseBase, kind: 'ack', by: 'manager', at: '2026-11-11T17:50:00.000Z' }
const CASE_ROUTE = ['store-001', 'admin']

test('a store case event reaches the store and the manager, never a driver', () => {
  for (const e of [reading, moved, service, caseEscalate, caseShare]) assert.deepEqual(coldchain(e, null, BOB), CASE_ROUTE)
  assert.deepEqual(coldchain(caseAck, null, MANAGER), CASE_ROUTE)
  assert.equal(coldchain(moved, null, BOB).some((c) => MARCUS.channels.includes(c)), false)
})

test('only that store crew (or the manager) acts on a store case; only the manager acknowledges', () => {
  refused(coldchain, { ...moved, by: 'sam' }, null, STORE_2)
  refused(coldchain, { ...moved, by: 'marcus' }, null, MARCUS)
  refused(coldchain, { ...moved, by: 'manager' }, null, BOB)
  assert.deepEqual(coldchain({ ...moved, by: 'manager' }, null, MANAGER), CASE_ROUTE)
  refused(coldchain, { ...caseAck, by: 'bob' }, null, BOB)
})

test('a driver cannot pass off their truck channel as the store on a truck case', () => {
  const asStore = { ...base, store_id: 'truck-TRK-101', by: 'marcus', at: '2026-11-05T23:00:00.000Z' }
  for (const kind of ['request', 'escalate']) refused(coldchain, { ...asStore, kind }, null, MARCUS)
  refused(coldchain, { ...asStore, kind: 'share', channel: 'messages' }, null, MARCUS)
  refused(coldchain, { ...asStore, kind: 'reply', reefer_temp_f: 38 }, null, MARCUS)
})

test('a driver cannot pass off their truck channel as a store', () => {
  const asTruck = { ...moved, by: 'marcus', store_id: 'truck-TRK-101', device_id: 'X', case_id: 'refrig::truck-TRK-101::X::2026-11-11' }
  refused(coldchain, asTruck, null, MARCUS)
  refused(coldchain, { ...asTruck, by: 'manager' }, null, MANAGER)
  refused(coldchain, { ...moved, store_id: 'admin', case_id: 'refrig::admin::CH-03::2026-11-11' }, null, MANAGER)
  const dc = { ...moved, by: 'manager', store_id: 'dc-01', case_id: 'refrig::dc-01::CH-03::2026-11-11' }
  assert.deepEqual(coldchain(dc, null, MANAGER), ['dc-01', 'admin'])
})

test('a store case event is checked like a truck one', () => {
  refused(coldchain, { ...reading, product_temp_f: '43' }, null, BOB)
  const { product_temp_f, ...noTemp } = reading
  refused(coldchain, noTemp, null, BOB)
  refused(coldchain, { ...caseShare, channel: 'fax' }, null, BOB)
  refused(coldchain, { ...moved, kind: 'request' }, null, BOB)
  refused(coldchain, { ...moved, case_id: 'refrig::store-002::CH-03::2026-11-11' }, null, BOB)
  refused(coldchain, { ...moved, case_id: 'refrig::store-001::FZ-01::2026-11-11' }, null, BOB)
  const { device_id, ...noDevice } = moved
  refused(coldchain, noDevice, null, BOB)
  refused(coldchain, { ...moved, note: 'edited' }, moved, BOB)
  refused(coldchain, { _deleted: true }, moved, BOB)
  assert.doesNotThrow(() => coldchain({ _deleted: true }, moved, MANAGER))
})

// Replenishment follow-up: the manager enacts Nomad's approved orders and transfers; the store
// crew signifies what happens to an out or low item. Store and manager only.
const repl = { type: 'replenishment_event', store_id: 'store-001', at: '2026-11-19T15:00:00.000Z' }
const enact = { ...repl, kind: 'enact', by: 'manager', proposal_id: 'po::store-001::2026-11-17', proposal_kind: 'purchase_order', day: '2026-11-17' }
const pull = { ...repl, kind: 'backroom_pull', by: 'bob', sku: 'SKU-GRC-DAIR-1027', item_name: 'Imported Milk', on_hand: 0, reorder_level: 12 }
const STORE_ROUTE = ['store-001', 'admin']

test('a replenishment event reaches the store and the manager, never a driver', () => {
  assert.deepEqual(coldchain(enact, null, MANAGER), STORE_ROUTE)
  assert.deepEqual(coldchain({ ...enact, proposal_kind: 'replenishment' }, null, MANAGER), STORE_ROUTE)
  assert.deepEqual(coldchain(pull, null, BOB), STORE_ROUTE)
  assert.deepEqual(coldchain({ ...pull, kind: 'dc_reorder' }, null, BOB), STORE_ROUTE)
  assert.deepEqual(coldchain({ ...pull, kind: 'recount' }, null, BOB), STORE_ROUTE)
  assert.deepEqual(coldchain({ ...pull, by: 'manager' }, null, MANAGER), STORE_ROUTE)
  assert.deepEqual(coldchain(enact, null, { imported: true }), STORE_ROUTE)
})

test('only the manager enacts; only that store crew (or the manager) signifies an item', () => {
  refused(coldchain, { ...enact, by: 'bob' }, null, BOB)
  refused(coldchain, enact, null, BOB)
  refused(coldchain, { ...pull, by: 'sam' }, null, STORE_2)
  refused(coldchain, { ...pull, by: 'marcus' }, null, MARCUS)
  refused(coldchain, { ...pull, by: 'manager' }, null, BOB)
  refused(coldchain, { ...pull, store_id: 'truck-TRK-101', by: 'marcus' }, null, MARCUS)
})

test('a replenishment event is checked like the others', () => {
  const { proposal_id, ...noProposal } = enact
  refused(coldchain, noProposal, null, MANAGER)
  refused(coldchain, { ...enact, proposal_kind: 'cold_chain_alert' }, null, MANAGER)
  const { sku, ...noSku } = pull
  refused(coldchain, noSku, null, BOB)
  refused(coldchain, { ...pull, kind: 'ship_it' }, null, BOB)
  refused(coldchain, { ...pull, at: '' }, null, BOB)
  refused(coldchain, { ...pull, kind: 'recount' }, pull, BOB)
  refused(coldchain, { _deleted: true }, pull, BOB)
  assert.deepEqual(coldchain({ _deleted: true }, pull, MANAGER), [])
})
