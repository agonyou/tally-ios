/**
 * inventory.coldchain: follow-up on Nomad's cold-chain and refrigeration alerts, one event per
 * action, never edited, so it is the record of who did what and when.
 *
 * Truck follow-up (type "cold_chain_event"), on a cold-chain alert:
 *   request   store crew asks the truck's driver to confirm the reefer temperature
 *   reply     the truck's driver reports the reading (role "driver", channel "truck-<id>")
 *   escalate  store crew sends the case to the manager
 *   share     store crew shared a written summary (Messages or Mail)
 *   ack       the manager (role "admin") acknowledged
 * Each event goes to the store, the truck's driver and the manager.
 *
 * Store case follow-up (type "refrig_event"), on a refrigeration alert's real excursion:
 *   reading   store crew took the product temperature by hand (product_temp_f)
 *   moved     store crew moved the product out of the failing case
 *   service   store crew called refrigeration service
 *   escalate, share, ack   as above
 * Each event goes to the store and the manager only; drivers never see it.
 *
 * Replenishment follow-up (type "replenishment_event"), on Nomad's approved orders and transfers:
 *   enact          the manager (role "admin") enacts an approved purchase order or DC transfer
 *                  (proposal_id, proposal_kind purchase_order or replenishment)
 *   backroom_pull  store crew restocks an out or low item from the backroom (sku)
 *   dc_reorder     store crew asks Nomad for an expedited DC reorder of an item (sku)
 *   recount        store crew flags an item for a physical recount (sku)
 * Each event goes to the store and the manager only. Nomad reads them from the bucket.
 *
 * Everyone signs their own events (by = their user name). Fails closed on anything else.
 */
function (doc, oldDoc) {
  var TRUCK_TYPE = "cold_chain_event", CASE_TYPE = "refrig_event", REPL_TYPE = "replenishment_event";
  var ADMIN = "admin", DRIVER = "driver";
  var TRUCK_KINDS = ["request", "reply", "escalate", "share", "ack"];
  var CASE_KINDS = ["reading", "moved", "service", "escalate", "share", "ack"];
  var SKU_KINDS = ["backroom_pull", "dc_reorder", "recount"];
  var PROPOSAL_KINDS = ["purchase_order", "replenishment"];
  function isEvent(d) { return d.type === TRUCK_TYPE || d.type === CASE_TYPE || d.type === REPL_TYPE; }
  var live = oldDoc && !oldDoc._deleted;

  if (doc._deleted) {
    if (!live || !isEvent(oldDoc)) throw ({ forbidden: "not a follow-up event" });
    requireRole(ADMIN);
    return;
  }
  if (!isEvent(doc)) {
    throw ({ forbidden: "only follow-up events belong in inventory.coldchain" });
  }
  if (live) throw ({ forbidden: "a logged event cannot change" });

  function text(field) {
    if (typeof doc[field] !== "string" || !doc[field]) throw ({ forbidden: field + " is required" });
    return doc[field];
  }
  var store = text("store_id"), by = text("by");
  text("at");
  // Every follow-up belongs to a store or a DC. Without this, a driver could name their own truck
  // channel as store_id and pass requireAccess([store, ADMIN]) on crew events, truck or store case.
  if (!/^(store|dc)-[A-Za-z0-9-]+$/.test(store)) throw ({ forbidden: "store_id must be a store (store-...) or a DC (dc-...)" });

  if (doc.type === REPL_TYPE) {
    requireUser(by);
    if (doc.kind === "enact") {
      text("proposal_id");
      if (PROPOSAL_KINDS.indexOf(doc.proposal_kind) < 0) {
        throw ({ forbidden: "proposal_kind must be one of " + PROPOSAL_KINDS.join(", ") });
      }
      requireRole(ADMIN);
    } else if (SKU_KINDS.indexOf(doc.kind) >= 0) {
      text("sku");
      requireAccess([store, ADMIN]);
    } else {
      throw ({ forbidden: "kind must be enact or one of " + SKU_KINDS.join(", ") });
    }
    channel(store);
    channel(ADMIN);
    return;
  }

  if (doc.type === CASE_TYPE) {
    var device = text("device_id");
    if (text("case_id").indexOf("refrig::" + store + "::" + device + "::") !== 0) {
      throw ({ forbidden: "case_id must start with refrig::<store_id>::<device_id>::" });
    }
    if (CASE_KINDS.indexOf(doc.kind) < 0) throw ({ forbidden: "kind must be one of " + CASE_KINDS.join(", ") });
    requireUser(by);
    if (doc.kind === "ack") {
      requireRole(ADMIN);
    } else {
      requireAccess([store, ADMIN]);
      if (doc.kind === "reading" && (typeof doc.product_temp_f !== "number" || isNaN(doc.product_temp_f))) {
        throw ({ forbidden: "a reading needs product_temp_f as a number" });
      }
      if (doc.kind === "share" && ["messages", "mail", "other"].indexOf(doc.channel) < 0) {
        throw ({ forbidden: "a share needs channel messages, mail or other" });
      }
    }
    channel(store);
    channel(ADMIN);
    return;
  }

  var truck = text("truck_id");
  if (text("case_id").indexOf("coldchain::" + truck + "::") !== 0) {
    throw ({ forbidden: "case_id must start with coldchain::<truck_id>::" });
  }
  if (TRUCK_KINDS.indexOf(doc.kind) < 0) throw ({ forbidden: "kind must be one of " + TRUCK_KINDS.join(", ") });

  requireUser(by);
  if (doc.kind === "reply") {
    requireRole(DRIVER);
    requireAccess(["truck-" + truck]);
    if (typeof doc.reefer_temp_f !== "number" || isNaN(doc.reefer_temp_f)) {
      throw ({ forbidden: "a reply needs reefer_temp_f as a number" });
    }
  } else if (doc.kind === "ack") {
    requireRole(ADMIN);
  } else {
    requireAccess([store, ADMIN]);
    if (doc.kind === "share" && ["messages", "mail", "other"].indexOf(doc.channel) < 0) {
      throw ({ forbidden: "a share needs channel messages, mail or other" });
    }
  }

  channel(store);
  channel("truck-" + truck);
  channel(ADMIN);
}
