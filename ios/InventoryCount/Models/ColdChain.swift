//  ColdChain.swift
//  The follow-up on a Nomad cold-chain alert, in inventory.coldchain: one event per action, never
//  edited (the access rules refuse it), so the events are the record of who did what and when.
//  A case is one store's follow-up on one truck for one alert day; its status is worked out
//  from its events. Pure: no database, so it can be checked on its own.

import Foundation

struct ColdChainEvent: Identifiable, Hashable {
    static let docType = "cold_chain_event"
    enum Kind: String, CaseIterable { case request, reply, escalate, share, ack }

    var id: String
    var kind: Kind
    var caseID: String
    var alertID: String
    var truckID: String
    var storeID: String
    var by: String
    var at: Date
    var note: String
    var reeferTempF: Double?
    var channel: String?     // share: messages, mail or other

    init?(id: String, dictionary d: [String: Any]) {
        guard (d["type"] as? String) == Self.docType, let kind = Kind(rawValue: d["kind"] as? String ?? ""),
              let caseID = d["case_id"] as? String, let truckID = d["truck_id"] as? String,
              let storeID = d["store_id"] as? String, let by = d["by"] as? String,
              let at = (d["at"] as? String).flatMap(ColdChainEvent.date) else { return nil }
        self.id = id; self.kind = kind; self.caseID = caseID; self.truckID = truckID; self.storeID = storeID
        self.by = by; self.at = at
        alertID = d["alert_id"] as? String ?? ""
        note = d["note"] as? String ?? ""
        reeferTempF = (d["reefer_temp_f"] as? NSNumber)?.doubleValue
        channel = d["channel"] as? String
    }

    /// A new event, signed by `by`. The id is unique per user and moment, so a new event never
    /// overwrites another.
    init(kind: Kind, key: ColdChainKey, by: String, note: String = "", reeferTempF: Double? = nil,
         channel: String? = nil, at: Date = Date()) {
        self.kind = kind; caseID = key.caseID; alertID = key.alertID; truckID = key.truckID; storeID = key.storeID
        self.by = by; self.at = at; self.note = note; self.reeferTempF = reeferTempF; self.channel = channel
        id = "ccevent::\(key.truckID)::\(key.day)::\(key.storeID)::\(Self.isoString(at))::\(by)"
    }

    var dictionary: [String: Any] {
        var d: [String: Any] = ["type": Self.docType, "kind": kind.rawValue, "case_id": caseID, "alert_id": alertID,
                                "truck_id": truckID, "store_id": storeID, "by": by, "at": Self.isoString(at)]
        if !note.isEmpty { d["note"] = note }
        if let reeferTempF { d["reefer_temp_f"] = reeferTempF }
        if let channel { d["channel"] = channel }
        return d
    }

    /// A temperature as people say it: 38, or 37.5 (never rounded away).
    static func degrees(_ f: Double) -> String {
        f == f.rounded() ? String(Int(f)) : String(format: "%.1f", f)
    }

    static func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// Which case: a store's follow-up on one truck named in one day's alert.
struct ColdChainKey: Hashable {
    var truckID: String
    var day: String          // the alert's day, e.g. 2026-11-05
    var storeID: String
    var alertID: String      // the Nomad proposal, e.g. coldchain::2026-11-05

    var caseID: String { "coldchain::\(truckID)::\(day)::\(storeID)" }
}

struct ColdChainCase: Identifiable, Hashable {
    enum Status: Hashable {
        case notContacted
        case waitingOnDriver(since: Date)          // the oldest request not yet answered
        case driverReplied(tempF: Double, at: Date)
        case sentToManager(at: Date)
        case acknowledged(by: String, at: Date)

        var isOpen: Bool { if case .acknowledged = self { return false }; return true }
    }

    var id: String { caseID }
    var caseID: String
    var truckID: String
    var storeID: String
    var events: [ColdChainEvent]    // oldest first

    /// The key to open this case: its truck, alert day and store, and the alert it follows.
    var key: ColdChainKey {
        let parts = caseID.components(separatedBy: "::")
        return ColdChainKey(truckID: truckID, day: parts.count > 2 ? parts[2] : "", storeID: storeID,
                            alertID: events.first?.alertID ?? "")
    }

    /// The newest reply, if the driver has answered.
    var latestReply: ColdChainEvent? { events.last { $0.kind == .reply } }

    var status: Status {
        if let ack = events.last(where: { $0.kind == .ack }) { return .acknowledged(by: ack.by, at: ack.at) }
        if let sent = events.last(where: { $0.kind == .escalate }) { return .sentToManager(at: sent.at) }
        let lastReplyAt = latestReply?.at ?? .distantPast
        if let waiting = events.first(where: { $0.kind == .request && $0.at > lastReplyAt }) {
            return .waitingOnDriver(since: waiting.at)
        }
        if let reply = latestReply, let temp = reply.reeferTempF { return .driverReplied(tempF: temp, at: reply.at) }
        return .notContacted
    }

    /// Every case these events make, newest activity first.
    static func cases(from events: [ColdChainEvent]) -> [ColdChainCase] {
        Dictionary(grouping: events, by: \.caseID).compactMap { caseID, evs in
            let sorted = evs.sorted { $0.at < $1.at }
            guard let first = sorted.first else { return nil }
            return ColdChainCase(caseID: caseID, truckID: first.truckID, storeID: first.storeID, events: sorted)
        }
        .sorted { ($0.events.last?.at ?? .distantPast) > ($1.events.last?.at ?? .distantPast) }
    }
}

/// Food-safety reminders: on the marks every `everyMinutes` from the alert, while the case is open.
enum ColdChainReminder {
    /// The next `count` reminder times after `now`, on the marks from `start`.
    static func fireDates(start: Date, now: Date, everyMinutes: Int, count: Int) -> [Date] {
        let step = TimeInterval(max(1, everyMinutes) * 60)
        let passed = max(0, now.timeIntervalSince(start))
        let next = (passed / step).rounded(.down) + 1
        return (0..<count).map { start.addingTimeInterval((next + Double($0)) * step) }
    }

    /// What the reminder says at `fire`, given the case as it is now.
    static func text(truckID: String, start: Date, fire: Date, status: ColdChainCase.Status) -> String {
        let minutes = Int((fire.timeIntervalSince(start) / 60).rounded())
        let head = "\(truckID) · \(minutes) min since Nomad's alert"
        switch status {
        case .notContacted: return "\(head) · driver not contacted yet"
        case .waitingOnDriver(let since):
            return "\(head) · waiting on driver since \(since.formatted(date: .omitted, time: .shortened))"
        case .driverReplied(let temp, _):
            return "\(head) · driver reported \(ColdChainEvent.degrees(temp)) °F · send it to your manager"
        case .sentToManager: return "\(head) · with your manager, not yet acknowledged"
        case .acknowledged: return "\(head) · acknowledged"
        }
    }
}

// MARK: - Store case follow-up (a refrigeration alert's real excursion)

/// One action on a failing case in the store, in inventory.coldchain (type "refrig_event"): the
/// crew takes the product temperature by hand, moves the product, calls service, sends it to the
/// manager, who acknowledges. Same rules as the truck follow-up: signed, never edited.
struct RefrigEvent: Identifiable, Hashable {
    static let docType = "refrig_event"
    enum Kind: String, CaseIterable { case reading, moved, service, escalate, share, ack }

    var id: String
    var kind: Kind
    var caseID: String
    var alertID: String
    var storeID: String
    var deviceID: String
    var by: String
    var at: Date
    var note: String
    var productTempF: Double?
    var channel: String?

    init?(id: String, dictionary d: [String: Any]) {
        guard (d["type"] as? String) == Self.docType, let kind = Kind(rawValue: d["kind"] as? String ?? ""),
              let caseID = d["case_id"] as? String, let storeID = d["store_id"] as? String,
              let deviceID = d["device_id"] as? String, let by = d["by"] as? String,
              let at = (d["at"] as? String).flatMap(ColdChainEvent.date) else { return nil }
        self.id = id; self.kind = kind; self.caseID = caseID; self.storeID = storeID; self.deviceID = deviceID
        self.by = by; self.at = at
        alertID = d["alert_id"] as? String ?? ""
        note = d["note"] as? String ?? ""
        productTempF = (d["product_temp_f"] as? NSNumber)?.doubleValue
        channel = d["channel"] as? String
    }

    init(kind: Kind, key: RefrigKey, by: String, note: String = "", productTempF: Double? = nil,
         channel: String? = nil, at: Date = Date()) {
        self.kind = kind; caseID = key.caseID; alertID = key.alertID; storeID = key.storeID; deviceID = key.deviceID
        self.by = by; self.at = at; self.note = note; self.productTempF = productTempF; self.channel = channel
        id = "rfevent::\(key.storeID)::\(key.deviceID)::\(key.day)::\(ColdChainEvent.isoString(at))::\(by)"
    }

    var dictionary: [String: Any] {
        var d: [String: Any] = ["type": Self.docType, "kind": kind.rawValue, "case_id": caseID, "alert_id": alertID,
                                "store_id": storeID, "device_id": deviceID, "by": by, "at": ColdChainEvent.isoString(at)]
        if !note.isEmpty { d["note"] = note }
        if let productTempF { d["product_temp_f"] = productTempF }
        if let channel { d["channel"] = channel }
        return d
    }
}

/// Which case: one store's failing unit named in one day's refrigeration alert.
struct RefrigKey: Hashable {
    var storeID: String
    var deviceID: String
    var day: String          // the alert's day
    var alertID: String      // the Nomad proposal, e.g. refrig::store-001::2026-11-11

    var caseID: String { "refrig::\(storeID)::\(deviceID)::\(day)" }
}

struct RefrigCase: Identifiable, Hashable {
    enum Status: Hashable {
        case notStarted
        case inProgress                         // something logged, not yet with the manager
        case sentToManager(at: Date)
        case acknowledged(by: String, at: Date)

        var isOpen: Bool { if case .acknowledged = self { return false }; return true }
    }

    var id: String { caseID }
    var caseID: String
    var storeID: String
    var deviceID: String
    /// The Nomad proposal this case answers. Kept on the case, not read from its events, so a case
    /// with nothing logged yet still points at its own alert.
    var alertID: String
    var events: [RefrigEvent]    // oldest first

    var key: RefrigKey {
        let parts = caseID.components(separatedBy: "::")
        return RefrigKey(storeID: storeID, deviceID: deviceID, day: parts.count > 3 ? parts[3] : "", alertID: alertID)
    }

    var productMoved: Bool { events.contains { $0.kind == .moved } }
    var serviceCalled: Bool { events.contains { $0.kind == .service } }
    var latestReading: RefrigEvent? { events.last { $0.kind == .reading } }

    var status: Status {
        if let ack = events.last(where: { $0.kind == .ack }) { return .acknowledged(by: ack.by, at: ack.at) }
        if let sent = events.last(where: { $0.kind == .escalate }) { return .sentToManager(at: sent.at) }
        return events.isEmpty ? .notStarted : .inProgress
    }

    /// What is still to do, in the order a crew does it.
    var toDo: [String] {
        var left: [String] = []
        if latestReading == nil { left.append("take the product temperature") }
        if !productMoved { left.append("move the product") }
        if !serviceCalled { left.append("call service") }
        if status == .notStarted || status == .inProgress { left.append("send to your manager") }
        return left
    }

    static func cases(from events: [RefrigEvent]) -> [RefrigCase] {
        Dictionary(grouping: events, by: \.caseID).compactMap { caseID, evs in
            let sorted = evs.sorted { $0.at < $1.at }
            guard let first = sorted.first else { return nil }
            let alertID = sorted.first { !$0.alertID.isEmpty }?.alertID ?? ""
            return RefrigCase(caseID: caseID, storeID: first.storeID, deviceID: first.deviceID, alertID: alertID, events: sorted)
        }
        .sorted { ($0.events.last?.at ?? .distantPast) > ($1.events.last?.at ?? .distantPast) }
    }

    /// One line for reminders and lists.
    func statusText(now: Date = Date()) -> String {
        switch status {
        case .notStarted: return "nothing logged yet"
        case .inProgress:
            var done: [String] = []
            if let r = latestReading?.productTempF { done.append("product \(ColdChainEvent.degrees(r)) °F") }
            if productMoved { done.append("product moved") }
            if serviceCalled { done.append("service called") }
            return done.isEmpty ? "in progress" : done.joined(separator: ", ")
        case .sentToManager(let at): return "with the manager since \(at.formatted(date: .omitted, time: .shortened))"
        case .acknowledged(let by, _): return "acknowledged by \(by)"
        }
    }
}

/// Food-safety reminders for a failing case, on the same marks as the truck ones.
enum RefrigReminder {
    static func text(name: String, start: Date, fire: Date, c: RefrigCase) -> String {
        let minutes = Int((fire.timeIntervalSince(start) / 60).rounded())
        let head = "\(name) · \(minutes) min since Nomad's alert"
        switch c.status {
        case .sentToManager: return "\(head) · with your manager, not yet acknowledged"
        case .acknowledged: return "\(head) · acknowledged"
        case .notStarted, .inProgress:
            let left = c.toDo
            return left.isEmpty ? head : "\(head) · still to do: " + left.joined(separator: ", ")
        }
    }
}

// MARK: - Replenishment follow-up (Nomad's approved orders and transfers, and out or low items)

/// One action on replenishment, in inventory.coldchain (type "replenishment_event"): the manager
/// enacts an approved purchase order or DC transfer; the store crew signifies what happens to an
/// out or low item (backroom pull, expedited DC reorder, recount). Signed and never edited, like the
/// other follow-ups; it syncs to the store and the manager, and Nomad reads it from the bucket.
struct ReplenishmentEvent: Identifiable, Hashable {
    static let docType = "replenishment_event"
    enum Kind: String, CaseIterable { case enact, backroomPull = "backroom_pull", dcReorder = "dc_reorder", recount }

    var id: String
    var kind: Kind
    var storeID: String
    var by: String
    var at: Date
    var proposalID: String     // enact
    var proposalKind: String   // enact: purchase_order or replenishment
    var day: String            // enact: the proposal's day
    var sku: String            // item kinds
    var itemName: String
    var onHand: Int?
    var reorderLevel: Int?

    init?(id: String, dictionary d: [String: Any]) {
        guard (d["type"] as? String) == Self.docType, let kind = Kind(rawValue: d["kind"] as? String ?? ""),
              let storeID = d["store_id"] as? String, let by = d["by"] as? String,
              let at = (d["at"] as? String).flatMap(ColdChainEvent.date) else { return nil }
        self.id = id; self.kind = kind; self.storeID = storeID; self.by = by; self.at = at
        proposalID = d["proposal_id"] as? String ?? ""
        proposalKind = d["proposal_kind"] as? String ?? ""
        day = d["day"] as? String ?? ""
        sku = d["sku"] as? String ?? ""
        itemName = d["item_name"] as? String ?? ""
        onHand = (d["on_hand"] as? NSNumber)?.intValue
        reorderLevel = (d["reorder_level"] as? NSNumber)?.intValue
    }

    /// The manager enacts an approved purchase order or DC transfer.
    init(enact proposal: ProposalDoc, storeID: String, by: String, at: Date = Date()) {
        kind = .enact; self.storeID = storeID; self.by = by; self.at = at
        proposalID = proposal.id; proposalKind = proposal.kind == .purchaseOrder ? "purchase_order" : "replenishment"
        day = proposal.day; sku = ""; itemName = ""
        id = "rpevent::\(storeID)::\(proposal.id)::\(ColdChainEvent.isoString(at))::\(by)"
    }

    /// The store crew signifies what happens to an out or low item.
    init(_ kind: Kind, item r: StockRecord, by: String, at: Date = Date()) {
        self.kind = kind; storeID = r.storeID; self.by = by; self.at = at
        proposalID = ""; proposalKind = ""; day = ""
        sku = r.sku; itemName = r.itemName; onHand = r.onHand; reorderLevel = r.reorderLevel
        id = "rpevent::\(r.storeID)::\(r.sku)::\(ColdChainEvent.isoString(at))::\(by)"
    }

    var dictionary: [String: Any] {
        var d: [String: Any] = ["type": Self.docType, "kind": kind.rawValue, "store_id": storeID,
                                "by": by, "at": ColdChainEvent.isoString(at)]
        if kind == .enact {
            d["proposal_id"] = proposalID; d["proposal_kind"] = proposalKind
            if !day.isEmpty { d["day"] = day }
        } else {
            d["sku"] = sku
            if !itemName.isEmpty { d["item_name"] = itemName }
            if let onHand { d["on_hand"] = onHand }
            if let reorderLevel { d["reorder_level"] = reorderLevel }
        }
        return d
    }
}
