import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

export function load(name) {
  const source = readFileSync(new URL(`../sync-functions/${name}`, import.meta.url), 'utf8')
  return (doc, oldDoc, who = {}) => run(source, doc, oldDoc, who)
}

// who.imported: a document written straight to the bucket (Nomad, with the SDK) and imported
// by App Services, which runs the function with admin rights, so every require passes. This is
// what an import test on a real endpoint proves; nothing here can.
// Otherwise who is a user: who.name, who.roles and who.channels, as their App Services access grants.
function run(source, doc, oldDoc, { imported = false, name = null, roles = [], channels: access = [] }) {
  const channels = []
  const deny = (why) => {
    throw { forbidden: why }
  }
  const requireRole = (role) => imported || roles.includes(role) || deny(`missing role ${role}`)
  const requireAccess = (names) =>
    imported || names.some((n) => access.includes(n)) || deny(`no access to ${names}`)
  const requireUser = (users) =>
    imported || [].concat(users).includes(name) || deny(`not user ${users}`)
  const channel = (name) => channels.push(name)
  const fn = new Function('requireRole', 'requireAccess', 'requireUser', 'channel', `return (${source})`)(
    requireRole,
    requireAccess,
    requireUser,
    channel,
  )
  fn(doc, oldDoc)
  return channels
}

export function refused(fn, doc, oldDoc, who) {
  try {
    fn(doc, oldDoc, who)
  } catch (err) {
    assert.ok(err && typeof err.forbidden === 'string', `expected forbidden, got ${err}`)
    return err.forbidden
  }
  assert.fail('the write was accepted')
}
