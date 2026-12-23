//  ProposalDoc.swift
//  What Nomad saved to inventory.proposals after a person approved it (type "proposal").
//  Read-only on the phone. The access rules send each one to the stores it is about:
//  purchase_order and count_check to one store, replenishment to every store a transfer goes
//  to, cold_chain_alert to everyone.

import Foundation

struct ProposalDoc: Identifiable, Hashable {
    static let docType = "proposal"

    enum Kind: String {
        case purchaseOrder = "purchase_order", replenishment, coldChainAlert = "cold_chain_alert", countCheck = "count_check"
        case shiftSummary = "shift_summary"
        case refrigerationAlert = "refrigeration_alert"
        case networkAlert = "network_alert"
    }

    struct OrderLine: Hashable { var sku, itemName, reason: String; var onHand, orderQuantity: Int }
    struct Transfer: Hashable { var sku, itemName, priority, reason: String; var toStoreIDs: [String]; var unitsPerStore, dcReserveUnits: Int }
    struct TruckAlert: Hashable { var truckID, severity, action: String; var driftF: Double }
    struct Finding: Hashable { var sku, itemName, action, priority, reason: String; var counted, systemOnHand, difference, orderQuantity: Int }
    struct StoreIoTFinding: Hashable {
        var name, deviceID, diagnosis, priority, action, evidence, confidence, zone, impact: String
        var unitsAtRisk, productsAtRisk: Int
        var affectedDevices: [String]
    }

    var id: String
    var kind: Kind
    var day: String
    var storeID: String
    var summary: String
    var status: String
    var toleranceF: Double?
    var lines: [OrderLine] = []
    var transfers: [Transfer] = []
    var needsSupplierOrder: [String] = []
    var alerts: [TruckAlert] = []
    var findings: [Finding] = []
    var iotFindings: [StoreIoTFinding] = []
    var highlights: [String] = []   // shift summary: things to act on
    var createdAt: Date?            // when Nomad saved it, if the workflow stamps created_at

    init?(id: String, dictionary d: [String: Any]) {
        guard (d["type"] as? String) == ProposalDoc.docType,
              let kind = Kind(rawValue: d["kind"] as? String ?? "") else { return nil }
        self.id = id; self.kind = kind
        day = d["day"] as? String ?? ""
        storeID = d["store_id"] as? String ?? ""
        summary = d["summary"] as? String ?? ""
        status = d["status"] as? String ?? ""
        toleranceF = Self.number(d["tolerance_f"])
        if let s = (d["created_at"] ?? d["approved_at"] ?? d["timestamp"] ?? d["at"]) as? String {
            createdAt = Self.parseDate(s)
        } else if let num = (d["created_at"] ?? d["approved_at"] ?? d["timestamp"]) as? NSNumber {
            let val = num.doubleValue
            createdAt = val > 1_000_000_000_000 ? Date(timeIntervalSince1970: val / 1000.0) : Date(timeIntervalSince1970: val)
        } else {
            createdAt = nil
        }
        lines = Self.list(d["lines"]).map {
            OrderLine(sku: Self.text($0["sku"]), itemName: Self.text($0["item_name"]), reason: Self.text($0["reason"]),
                      onHand: Self.int($0["on_hand"]), orderQuantity: Self.int($0["order_quantity"]))
        }
        transfers = Self.list(d["transfers"]).map {
            Transfer(sku: Self.text($0["sku"]), itemName: Self.text($0["item_name"]), priority: Self.text($0["priority"]),
                     reason: Self.text($0["reason"]), toStoreIDs: ($0["to_store_ids"] as? [Any] ?? []).compactMap { $0 as? String },
                     unitsPerStore: Self.int($0["units_per_store"]), dcReserveUnits: Self.int($0["dc_reserve_units"]))
        }
        needsSupplierOrder = (Self.value(d["needs_supplier_order"]) as? [Any] ?? []).compactMap { $0 as? String }
        alerts = Self.list(d["alerts"]).map {
            TruckAlert(truckID: Self.text($0["truck_id"]), severity: Self.text($0["severity"]), action: Self.text($0["action"]),
                       driftF: Self.number($0["drift_f"]) ?? 0)
        }
        highlights = (Self.value(d["highlights"]) as? [Any] ?? []).compactMap { $0 as? String }
        findings = Self.list(d["findings"]).map {
            Finding(sku: Self.text($0["sku"]), itemName: Self.text($0["item_name"]), action: Self.text($0["action"]),
                    priority: Self.text($0["priority"]), reason: Self.text($0["reason"]), counted: Self.int($0["counted"]),
                    systemOnHand: Self.int($0["system_on_hand"]), difference: Self.int($0["difference"]),
                    orderQuantity: Self.int($0["order_quantity"]))
        }
        iotFindings = Self.list(d["findings"]).map {
            StoreIoTFinding(
                name: Self.text($0["name"]),
                deviceID: Self.text($0["device_id"]),
                diagnosis: Self.text($0["diagnosis"]),
                priority: Self.text($0["priority"]),
                action: Self.text($0["action"]),
                evidence: Self.text($0["evidence"]),
                confidence: Self.text($0["confidence"]),
                zone: Self.text($0["zone"]),
                impact: Self.text($0["impact"]),
                unitsAtRisk: Self.int($0["units_at_risk"]),
                productsAtRisk: Self.int($0["products_at_risk"]),
                affectedDevices: ($0["affected_devices"] as? [Any] ?? []).compactMap { $0 as? String }
            )
        }
    }

    /// Whether a crew at `store` should see this. The access rules already route it; this also
    /// keeps a proposal that reached the phone some other way (peer-to-peer) off the wrong store.
    func isFor(store: String?) -> Bool {
        switch kind {
        case .coldChainAlert: return true
        case .purchaseOrder, .countCheck, .shiftSummary, .refrigerationAlert, .networkAlert:
            return store != nil && storeID == store
        case .replenishment: return store.map { s in transfers.contains { $0.toStoreIDs.contains(s) } } ?? false
        }
    }

    func transfers(to store: String) -> [Transfer] { transfers.filter { $0.toStoreIDs.contains(store) } }

    var title: String {
        switch kind {
        case .purchaseOrder: return "Purchase order"
        case .replenishment: return "Transfers from the DC"
        case .coldChainAlert: return "Cold-chain alert"
        case .countCheck: return "Count check"
        case .shiftSummary: return "Shift summary"
        case .refrigerationAlert: return "Refrigeration watch"
        case .networkAlert: return "Store network watch"
        }
    }

    var systemImage: String {
        switch kind {
        case .purchaseOrder: return "cart"
        case .replenishment: return "shippingbox"
        case .coldChainAlert: return "thermometer.snowflake"
        case .countCheck: return "checklist"
        case .shiftSummary: return "text.alignleft"
        case .refrigerationAlert: return "snowflake"
        case .networkAlert: return "wifi.exclamationmark"
        }
    }

    // MARK: - Reading what Nomad wrote

    /// A list field. Nomad keeps a whole-value reference as JSON (a real list), but a list that
    /// arrives as JSON text is read too.
    private static func list(_ raw: Any?) -> [[String: Any]] {
        (value(raw) as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }
    private static func value(_ raw: Any?) -> Any? {
        if let s = raw as? String, let data = s.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) {
            return parsed
        }
        return raw
    }
    private static func text(_ raw: Any?) -> String { raw as? String ?? "" }
    private static func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
    private static func int(_ raw: Any?) -> Int { Int(number(raw) ?? 0) }

    // MARK: - Date parsing and comparison across runs and time zones

    static func parseDate(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    /// Whether this proposal is strictly newer than `other`.
    /// 1. Compares explicit `createdAt` timestamps if both exist.
    /// 2. If timestamps are on either side of midnight UTC, explicit `createdAt` correctly determines the order regardless of day string.
    /// 3. If only one has `createdAt`, the one with an explicit timestamp wins if on the same day or later.
    /// 4. If neither has `createdAt`, compares `day` lexicographically, breaking ties by document `id`.
    func isNewer(than other: ProposalDoc) -> Bool {
        if let t1 = self.createdAt, let t2 = other.createdAt {
            return t1 > t2
        }
        if self.createdAt != nil {
            if self.day >= other.day { return true }
            return false
        }
        if other.createdAt != nil {
            if self.day > other.day { return true }
            return false
        }
        if self.day != other.day {
            return self.day > other.day
        }
        return self.id > other.id
    }

    /// Human-friendly relative time label that accurately handles UTC moments and time zones.
    /// - If `date` is present: uses precise relative presentation ("just now", "5 minutes ago", "1 hour ago").
    /// - If only `day` is present: compares days in the user's current calendar ("today", "yesterday")
    ///   rather than calculating the delta to midnight UTC.
    static func relativeTimeString(from date: Date?, day: String?, relativeTo now: Date = Date(), calendar: Calendar = .current) -> String {
        if let date {
            let interval = now.timeIntervalSince(date)
            if interval >= -60 && interval < 60 {
                return "just now"
            }
            let formatter = RelativeDateTimeFormatter()
            formatter.dateTimeStyle = .named
            formatter.calendar = calendar
            return formatter.localizedString(for: date, relativeTo: now)
        }
        if let day, !day.isEmpty {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = TimeZone(secondsFromGMT: 0)
            if let d = df.date(from: day) {
                let localCal = calendar
                let localNowDay = localCal.dateComponents([.year, .month, .day], from: now)
                var utcCal = Calendar(identifier: .gregorian)
                utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
                let propDay = utcCal.dateComponents([.year, .month, .day], from: d)
                if localNowDay.year == propDay.year && localNowDay.month == propDay.month && localNowDay.day == propDay.day {
                    return "today"
                }
                return d.formatted(date: .abbreviated, time: .omitted)
            }
            return day
        }
        return "recently"
    }
}
