import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { load, refused } from './harness.mjs'

// The sample store (capella/seed/store-001.json) is written through the Admin REST API, which
// runs each access rule with admin rights. Every document must be accepted by its collection's
// rule and land in the channels the demo users hold, or it would never reach a phone.
const seed = JSON.parse(readFileSync(new URL('../seed/store-001.json', import.meta.url), 'utf8'))
const rule = (collection) => load(`${collection}-sync-function.js`)

// What setup-capella.sh and seed-store-data.sh grant.
const bob = { name: 'bob', roles: [], channels: ['bob', 'crew-a', 'store-001', 'stores'] }
const marcus = { name: 'marcus', roles: ['driver'], channels: ['truck-TRK-101'] }
const reaches = (channels, who) => channels.some((c) => who.channels.includes(c))

const collections = ['catalog', 'counts', 'locations', 'trucks', 'shipments', 'proposals']

test('the seed file has only collections the endpoint links', () => {
  const keys = Object.keys(seed).filter((k) => !k.startsWith('_'))
  assert.deepEqual(keys.sort(), [...collections].sort())
})

for (const collection of collections) {
  test(`${collection}: every sample document is accepted and reaches the store crew`, () => {
    const fn = rule(collection)
    const ids = new Set()
    for (const { _id, ...doc } of seed[collection]) {
      assert.ok(_id && !ids.has(_id), `unique _id: ${_id}`)
      ids.add(_id)
      const channels = fn(doc, null, { imported: true })
      assert.ok(channels.includes('admin'), `${_id} reaches the manager`)
      assert.ok(reaches(channels, bob), `${_id} reaches bob, got ${channels}`)
    }
  })

  test(`${collection}: a store crew member cannot write the sample documents`, () => {
    const fn = rule(collection)
    for (const { _id, ...doc } of seed[collection]) refused(fn, doc, null, bob)
  })
}

test('the driver gets only his truck and its delivery', () => {
  const seen = []
  for (const collection of collections) {
    const fn = rule(collection)
    for (const { _id, ...doc } of seed[collection]) {
      if (reaches(fn(doc, null, { imported: true }), marcus)) seen.push(_id)
    }
  }
  assert.deepEqual(seen.sort(), ['shipment::out::SHP-OUT-8003', 'truck::TRK-101'])
})

test('every stock record and manifest line names a product in the catalog', () => {
  const skus = new Set(seed.catalog.map((p) => p.sku))
  for (const s of seed.counts) assert.ok(skus.has(s.sku), `stock ${s.sku}`)
  for (const sh of seed.shipments) for (const m of sh.manifest) assert.ok(skus.has(m.sku), `manifest ${m.sku}`)
  const upcs = seed.catalog.map((p) => p.code.value)
  assert.equal(new Set(upcs).size, upcs.length, 'barcodes are unique')
})

test('every stock record sits at a bay in locations', () => {
  const key = (l) => `${l.rack}/${l.shelf}/${l.bin}`
  const bays = new Set(seed.locations.map((l) => key(l.location)))
  for (const s of seed.counts) assert.ok(bays.has(key(s.location)), `bay for ${s.sku}`)
})
