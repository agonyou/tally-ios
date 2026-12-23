//  DeliveriesView.swift
//  Deliveries and trucks: what is coming to this store, on which truck, and whether each truck's
//  refrigeration is in range. "In range" uses the tolerance of Nomad's newest approved cold-chain
//  alert (3 °F when there is none), and a truck that alert names is flagged. Read-only.

import SwiftUI

struct DeliveriesView: View {
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState
    @State private var expanded: Set<String> = []
    @State private var collapsed: Set<String> = []
    private let collapsedRows = 3

    static func driverTruckID(currentTruckID: String?, role: UserRole, username: String, trucks: [Truck]) -> String? {
        if let id = currentTruckID, !id.isEmpty { return id }
        guard role == .driver else { return nil }
        let trimmed = username.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, let match = trucks.first(where: { $0.driverName.localizedCaseInsensitiveContains(trimmed) }) {
            return match.truckID
        }
        return trucks.first?.truckID ?? "TRK-101"
    }

    static func driverShipments(for truckID: String, truck: Truck?, shipments: [Shipment]) -> [Shipment] {
        let assigned = truck?.assignedShipmentIDs ?? []
        let matching = shipments.filter { $0.truckID == truckID || assigned.contains($0.id) }
        return matching.sorted { a, b in
            let aEnRoute = a.status == "en_route"
            let bEnRoute = b.status == "en_route"
            if aEnRoute != bEnRoute { return aEnRoute }
            if let ai = assigned.firstIndex(of: a.id), let bi = assigned.firstIndex(of: b.id), ai != bi {
                return ai < bi
            }
            return a.shipmentID < b.shipmentID
        }
    }

    var body: some View {
        let store = AppConfig.currentStoreID
        let alert = database.proposals.first { $0.kind == .coldChainAlert }
        let tolerance = alert?.toleranceF ?? 3
        let openCaseTrucks = database.coldChainCases.filter { $0.status.isOpen && !$0.events.isEmpty }.map(\.truckID)
        let alerted = Set((alert?.alerts.map(\.truckID) ?? []) + openCaseTrucks)
        let driverTruck = Self.driverTruckID(
            currentTruckID: AppConfig.currentTruckID,
            role: auth.currentRole,
            username: auth.username,
            trucks: database.trucks
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let truckID = driverTruck {
                    let myTruck = database.trucks.first { $0.truckID == truckID }
                    let cargo = Self.driverShipments(for: truckID, truck: myTruck, shipments: database.shipments)
                    ScreenHeader(
                        title: "Truck & cargo",
                        subtitle: myTruck.map { "\($0.truckID) · \($0.name)" } ?? "Assigned to \(truckID)"
                    )
                    Eyebrow(text: "Your truck · tolerance \(Int(tolerance)) °F")
                    if let myTruck {
                        truckRow(myTruck, tolerance: tolerance, alerted: alerted)
                    } else {
                        Text("Truck \(truckID) telemetry not synced yet.")
                            .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }

                    Eyebrow(text: "Cargo on \(truckID) · \(cargo.count) shipment\(cargo.count == 1 ? "" : "s")")
                    if cargo.isEmpty {
                        Text("No shipments assigned to \(truckID) yet.")
                            .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                    ForEach(cargo) {
                        shipment($0, tolerance: tolerance, alerted: alerted, isDriver: true, defaultExpanded: cargo.count == 1)
                    }
                } else {
                    let coming = store.map { s in database.shipments.filter { $0.storeID == s } } ?? []
                    ScreenHeader(title: "Deliveries and trucks", subtitle: store.map { "Coming to \($0)" })
                    Eyebrow(text: "Coming to this store · \(coming.count)")
                    if coming.isEmpty {
                        Text(store == nil ? "Set your crew to your store to see its deliveries." : "No deliveries on the way.")
                            .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                    ForEach(coming) { shipment($0, tolerance: tolerance, alerted: alerted) }

                    Eyebrow(text: "Fleet · \(database.trucks.count) truck\(database.trucks.count == 1 ? "" : "s") · tolerance \(Int(tolerance)) °F")
                    if database.trucks.isEmpty {
                        Text("No trucks synced yet.").font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                    ForEach(database.trucks.sorted { Self.attention($0, tolerance, alerted) > Self.attention($1, tolerance, alerted) }) {
                        truckRow($0, tolerance: tolerance, alerted: alerted)
                    }
                }
            }
            .padding(16)
        }
        .background(CDS.surfaceSunken.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Shipments

    private func shipment(_ s: Shipment, tolerance: Double, alerted: Set<String>, isDriver: Bool = false, defaultExpanded: Bool = false) -> some View {
        let truck = database.trucks.first { $0.truckID == s.truckID }
        let isExpanded = defaultExpanded ? !collapsed.contains(s.id) : expanded.contains(s.id)
        let all = isExpanded || s.lines.count <= collapsedRows
        let details: [String] = isDriver
            ? [s.destinationName.isEmpty ? "To \(s.storeID)" : "To \(s.destinationName) (\(s.storeID))",
               s.dockDoor.isEmpty ? nil : s.dockDoor,
               "\(s.totalUnits.formatted()) units",
               s.pallets > 0 ? "\(s.pallets) pallets" : nil].compactMap { $0 }
            : [s.originName.isEmpty ? nil : "From \(s.originName)",
               s.dockDoor.isEmpty ? nil : "to \(s.dockDoor)",
               "\(s.totalUnits.formatted()) units",
               s.pallets > 0 ? "\(s.pallets) pallets" : nil].compactMap { $0 }
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox").font(.system(size: 15, weight: .semibold)).foregroundStyle(CDS.ink)
                        Text(s.shipmentID.replacingOccurrences(of: "-", with: "\u{2011}"))
                            .font(CDS.mono(15, weight: .bold, relativeTo: .subheadline))
                            .foregroundStyle(CDS.ink)
                            .lineLimit(1)
                        Spacer()
                        Badge(text: s.status.replacingOccurrences(of: "_", with: " ").capitalized, color: CDS.info)
                        if s.priority == "high" { Badge(text: "High priority", color: CDS.red700) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox").font(.system(size: 15, weight: .semibold)).foregroundStyle(CDS.ink)
                            Text(s.shipmentID.replacingOccurrences(of: "-", with: "\u{2011}"))
                                .font(CDS.mono(16, weight: .bold, relativeTo: .subheadline))
                                .foregroundStyle(CDS.ink)
                                .lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            Badge(text: s.status.replacingOccurrences(of: "_", with: " ").capitalized, color: CDS.info)
                            if s.priority == "high" { Badge(text: "High priority", color: CDS.red700) }
                        }
                    }
                }
                Text(Self.eta(s)).font(CDS.body(15, weight: .semibold)).foregroundStyle(CDS.ink)
                Text(details.joined(separator: " · "))
                    .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                // The truck carrying it (omitted in driver mode where the truck header card is shown above).
                if !isDriver {
                    if let truck {
                        truckRow(truck, tolerance: tolerance, alerted: alerted)
                    } else if !s.truckID.isEmpty {
                        Text("Truck \(s.truckID): details not synced yet").font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                }
                ForEach(all ? s.lines : Array(s.lines.prefix(collapsedRows)), id: \.self) { l in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.name).font(CDS.body(15, weight: .semibold, relativeTo: .headline)).foregroundStyle(CDS.ink)
                            Text("\(l.sku) · \(l.cases) cases · \(l.temperatureClass)").font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                        }
                        Spacer(minLength: 8)
                        Text("\(l.totalUnits)").font(CDS.mono(16, weight: .bold, relativeTo: .body)).foregroundStyle(CDS.ink)
                    }
                }
                if s.lines.count > collapsedRows {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if defaultExpanded {
                                if collapsed.contains(s.id) { collapsed.remove(s.id) } else { collapsed.insert(s.id) }
                            } else {
                                if expanded.contains(s.id) { expanded.remove(s.id) } else { expanded.insert(s.id) }
                            }
                        }
                    } label: {
                        Label(all ? "Show fewer" : "Show all \(s.lines.count) lines", systemImage: all ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    private static func eta(_ s: Shipment) -> String {
        guard let eta = s.estimatedDelivery else { return "No delivery time yet" }
        let when = eta.formatted(date: .abbreviated, time: .shortened)
        return eta < Date() && s.status != "delivered" ? "Was due \(when)" : "Due \(when)"
    }

    // MARK: - Trucks

    /// 2 = flagged by Nomad, 1 = out of range, 0 = fine or no reefer.
    private static func attention(_ t: Truck, _ tolerance: Double, _ alerted: Set<String>) -> Int {
        if alerted.contains(t.truckID) { return 2 }
        if let d = t.driftF, abs(d) > tolerance { return 1 }
        return 0
    }

    private func truckRow(_ t: Truck, tolerance: Double, alerted: Set<String>) -> some View {
        let level = Self.attention(t, tolerance, alerted)
        let tint: Color = level == 0 ? CDS.success : CDS.amberText
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: t.driftF == nil ? "truck.box" : "thermometer.snowflake")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(t.driftF == nil ? CDS.inkSecondary : tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(t.truckID).font(CDS.mono(14, weight: .bold, relativeTo: .subheadline)).foregroundStyle(CDS.ink)
                    if level == 2 { Badge(text: "Nomad alert", color: CDS.amber) }
                }
                Text(t.name).font(CDS.body(14)).foregroundStyle(CDS.inkSecondary)
                Text(Self.reefer(t, tolerance: tolerance)).font(CDS.body(14, weight: .semibold)).foregroundStyle(t.driftF == nil ? CDS.inkSecondary : tint)
                Text([t.status.replacingOccurrences(of: "_", with: " "),
                      t.driverName.isEmpty ? nil : "driver \(t.driverName)",
                      t.routeStops.isEmpty ? nil : "stops \(t.routeStops.joined(separator: ", "))",
                      t.lastPing.map { "last ping \($0.formatted(.relative(presentation: .named)))" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                if level == 2 { ColdChainFollowUpLink(truckID: t.truckID).padding(.top, 4) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(level == 0 ? CDS.surface : CDS.amberTint, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(level == 0 ? CDS.borderSubtle : CDS.amberSoft))
        .accessibilityElement(children: level == 2 ? .contain : .combine)
    }

    private static func reefer(_ t: Truck, tolerance: Double) -> String {
        guard let temp = t.reeferTempF, let set = t.setPointF, let d = t.driftF else { return "No refrigeration reading" }
        let state = abs(d) > tolerance ? String(format: "%+.0f °F off", d) : "in range"
        return String(format: "Reefer %.0f °F, set %.0f °F: ", temp, set) + state
    }
}
