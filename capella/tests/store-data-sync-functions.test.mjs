import assert from 'node:assert/strict'
import { test } from 'node:test'

import { load, refused } from './harness.mjs'

const counts = load('counts-sync-function.js')
const catalog = load('catalog-sync-function.js')
const trucks = load('trucks-sync-function.js')
const shipments = load('shipments-sync-function.js')
const proposals = load('proposals-sync-function.js')

// Written to the bucket (Nomad, data loads) and imported by App Services with admin rights.
const IMPORT = { imported: true }
const MANAGER = { roles: ['admin'], channels: ['admin'] }
// A crew at store-001: the store id is the team.
const STORE_1 = { channels: ['store-001'] }
const STORE_2 = { channels: ['store-002'] }

// Shapes as read from the demo cluster on 2026-11-05.
const STOCK = {
  store_id: 'store-001',
  store_name: 'Celios Downtown Supermarket',
  sku: 'SKU-GRC-BEV-00705',
  item_name: 'Coca-Cola 100% Orange Juice with Calcium (Pack 5)',
  stock_quantity: 19,
  reorder_level: 49,
  stock_status: 'low_stock',
  sales_volume_30d: 196,
  location: { site: 'generalstore-01', rack: 'Aisle 3', shelf: 'Shelf 1', bin: 'Bin 1' },
}
const SHELF_COUNT = {
  type: 'count',
  kind: 'entry',
  team: 'store-001',
  store_id: 'store-001',
  sku: 'SKU-GRC-BEV-00705',
  item_name: 'Coca-Cola 100% Orange Juice with Calcium (Pack 5)',
  count: 17,
  location: { site: 'generalstore-01', rack: 'Aisle 3', shelf: 'Shelf 1', bin: 'Bin 1' },
  captured_by: 'a1b2c3d4',
  captured_at: '2026-11-05T14:02:11.000Z',
}
const PRODUCT = {
  sku: 'SKU-GRC-DAIR-1027',
  name: 'Imported Milk',
  brand: 'BudgetBest',
  department: 'Grocery',
  code: { type: 'upc', value: '010000100280' },
  unit_price: 5.18,
}
const TRUCK = {
  type: 'truck',
  truck_id: 'TRK-101',
  telematics: { reefer_temp_f: 39, set_point_f: 34 },
}
const SHIPMENT = {
  type: 'shipment',
  shipment_id: 'SHP-OUT-8003',
  destination: { store_id: 'store-001', site: 'celios-downtown' },
  status: 'loading',
}

test("a store's stock records reach that store's crew, and only an admin writes them", () => {
  assert.deepEqual(counts(STOCK, null, IMPORT), ['store-001', 'admin'])
  assert.match(refused(counts, STOCK, null, STORE_1), /role admin/)
  assert.match(refused(counts, { ...STOCK, stock_quantity: 999 }, STOCK, STORE_1), /role admin/)
  assert.match(refused(counts, { _deleted: true }, STOCK, STORE_1), /role admin/)
  assert.deepEqual(counts({ _deleted: true }, STOCK, MANAGER), [])
})

test('a stock record with captured_by null is still a stock record', () => {
  assert.deepEqual(counts({ ...STOCK, captured_by: null }, null, IMPORT), ['store-001', 'admin'])
  assert.match(refused(counts, { ...STOCK, captured_by: null }, null, STORE_1), /role admin/)
})

test('a stock record and a phone count cannot turn into each other', () => {
  assert.match(refused(counts, SHELF_COUNT, STOCK, IMPORT), /stock record cannot become/)
  assert.match(refused(counts, STOCK, SHELF_COUNT, IMPORT), /cannot become a stock record/)
  // A count carrying captured_by is never mistaken for a stock record.
  assert.deepEqual(counts({ ...SHELF_COUNT, stock_quantity: 5 }, null, STORE_1), [
    'store-001',
    'admin',
  ])
})

test("a crew counts its own store with store_id and sku; not another store's", () => {
  assert.deepEqual(counts(SHELF_COUNT, null, STORE_1), ['store-001', 'admin'])
  assert.match(refused(counts, SHELF_COUNT, null, STORE_2), /no access/)
  assert.match(
    refused(counts, { ...SHELF_COUNT, store_id: 'store-002' }, null, STORE_1),
    /store_id must be the count's team/,
  )
  assert.match(refused(counts, { ...SHELF_COUNT, sku: 42 }, null, STORE_1), /sku must be text/)
})

test('store products are readable by everyone and written only by an admin', () => {
  assert.deepEqual(catalog(PRODUCT, null, IMPORT), ['stores', 'admin'])
  assert.match(refused(catalog, PRODUCT, null, STORE_1), /role admin/)
  assert.match(refused(catalog, { _deleted: true }, PRODUCT, STORE_1), /role admin/)
  // A crew's own catalog item (it has a team) still follows the team rules.
  const ITEM = { type: 'catalog_item', team: 'store-001', code: PRODUCT.code, name: 'Milk' }
  assert.deepEqual(catalog(ITEM, null, STORE_1), ['store-001', 'admin'])
  assert.match(refused(catalog, ITEM, PRODUCT, IMPORT), /product cannot become/)
})

test('trucks are readable by everyone; only an admin writes them', () => {
  assert.deepEqual(trucks(TRUCK, null, IMPORT), ['stores', 'truck-TRK-101', 'admin'])
  assert.match(refused(trucks, TRUCK, null, STORE_1), /role admin/)
  assert.match(refused(trucks, { ...TRUCK, type: 'x' }, null, IMPORT), /only trucks/)
  assert.match(refused(trucks, { type: 'truck' }, null, IMPORT), /truck_id/)
})

test("a shipment reaches its destination store's crew and assigned truck's driver", () => {
  assert.deepEqual(shipments(SHIPMENT, null, IMPORT), ['store-001', 'admin'])
  assert.deepEqual(
    shipments({ ...SHIPMENT, assigned_truck: 'truck::TRK-101' }, null, IMPORT),
    ['store-001', 'truck-TRK-101', 'admin'],
  )
  assert.match(refused(shipments, SHIPMENT, null, STORE_1), /role admin/)
  assert.match(refused(shipments, { ...SHIPMENT, destination: {} }, null, IMPORT), /store_id/)
})

test('each proposal reaches the stores it is about', () => {
  const po = { type: 'proposal', kind: 'purchase_order', store_id: 'store-001', day: '2026-11-05' }
  assert.deepEqual(proposals(po, null, IMPORT), ['store-001', 'admin'])
  const check = { ...po, kind: 'count_check' }
  assert.deepEqual(proposals(check, null, IMPORT), ['store-001', 'admin'])
  const shift = { ...po, kind: 'shift_summary', summary: 'Counted 412 units.', highlights: [] }
  assert.deepEqual(proposals(shift, null, IMPORT), ['store-001', 'admin'])
  const plan = {
    type: 'proposal',
    kind: 'replenishment',
    day: '2026-11-05',
    transfers: [
      { sku: 'A', to_store_ids: ['store-002', 'store-003'] },
      { sku: 'B', to_store_ids: ['store-003'] },
    ],
  }
  assert.deepEqual(proposals(plan, null, IMPORT), ['store-002', 'store-003', 'admin'])
  const alert = { type: 'proposal', kind: 'cold_chain_alert', day: '2026-11-05', alerts: [] }
  assert.deepEqual(proposals(alert, null, IMPORT), ['stores', 'admin'])
})

test('a phone cannot write a proposal, and unknown kinds fail closed', () => {
  const po = { type: 'proposal', kind: 'purchase_order', store_id: 'store-001', day: '2026-11-05' }
  assert.match(refused(proposals, po, null, STORE_1), /role admin/)
  assert.match(refused(proposals, { ...po, kind: 'refund' }, null, IMPORT), /unknown proposal kind/)
  assert.match(refused(proposals, { ...po, store_id: '' }, null, IMPORT), /store_id/)
  assert.match(refused(proposals, { ...po, type: 'x' }, null, IMPORT), /only proposals/)
})

test("Nomad's store IoT alerts reach that store's crew (or the DC) and the manager", () => {
  const refrig = { type: 'proposal', kind: 'refrigeration_alert', store_id: 'store-001', day: '2026-11-10' }
  assert.deepEqual(proposals(refrig, null, IMPORT), ['store-001', 'admin'])
  const network = { ...refrig, kind: 'network_alert', store_id: 'dc-01' }
  assert.deepEqual(proposals(network, null, IMPORT), ['dc-01', 'admin'])
  assert.match(refused(proposals, refrig, null, STORE_1), /role admin/)
  assert.match(refused(proposals, { ...refrig, store_id: '' }, null, IMPORT), /store_id/)
})
