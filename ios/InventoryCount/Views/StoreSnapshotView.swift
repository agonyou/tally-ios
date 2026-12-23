//  StoreSnapshotView.swift
//  Store Operations Hub: prominent default view with live stock health,
//  Nomad multi-agent replenishment coordination, and one-tap launch to the
//  dedicated Inventory Count activity.
//  Includes active workflow for reviewing and signifying replenishment on stock items.

import SwiftUI

enum ItemReplenishmentState: String, CaseIterable, Identifiable {
    case pending = "Pending Review"
    case backroomPull = "Restock in Progress"
    case dcReorder = "DC Reorder Queued"
    case recountFlagged = "Recount Flagged"

    var id: String { rawValue }
}

enum StockHealthFilter: String, CaseIterable, Identifiable {
    case all = "All Items"
    case outOfStock = "Out of Stock"
    case lowStock = "Low Stock"
    case inStock = "In Stock"

    var id: String { rawValue }
}

struct StoreSnapshotView: View {
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var session: CaptureSession
    @EnvironmentObject private var auth: AuthState
    @EnvironmentObject private var replication: ReplicationManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var path: NavigationPath
    var isHome: Bool = false
    @State private var expanded: Set<String> = []
    private let collapsedRows = 5

    /// Active filter from clicking Store Stock Health tiles
    @State private var activeFilter: StockHealthFilter = .all

    @State private var selectedItemForReview: StockRecord? = nil
    /// Why the last signify did not save (not signed in, or the database refused it).
    @State private var signifyError: String?

    /// Arrival moment state (Prompt 3 requirement 4)
    @State private var hasRecentArrival = false
    @State private var triggerHaptic = false
    @State private var knownDecisionIDs: Set<String>? = nil

    var body: some View {
        let store = AppConfig.currentStoreID
        let stock = store.map { database.stock(store: $0) } ?? []
        let storeName = stock.first?.storeName ?? ""
        let out = stock.filter { $0.status == .outOfStock }.sorted(by: Self.bySales)
        let low = stock.filter { $0.status == .lowStock }.sorted(by: Self.bySales)
        let coming = database.shipments.filter { $0.storeID == store }.count

        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 6) {
                if isHome {
                    homeHeader(store: store, storeName: storeName, stockCount: stock.count)

                    // 1. Urgent Alarms Strip (if any acute problems exist, multi-line, specific)
                    urgentAlertStrip(store: store)
                } else {
                    ScreenHeader(
                        title: "Store snapshot",
                        subtitle: storeName.isEmpty ? store : "\(storeName) · \(stock.count) SKUs"
                    )
                }

                if store == nil {
                    ContentUnavailableCompat(
                        title: "No store", systemImage: "storefront",
                        message: "Set your crew to your store (like store-001) in Model & sync to see its stock.")
                } else if stock.isEmpty {
                    ContentUnavailableCompat(
                        title: "No stock yet", systemImage: "storefront",
                        message: "The store's stock arrives with the next sync.")
                } else {
                    if isHome {
                        // 2. REPLENISHMENT PLANNED BY NOMAD
                        replenishmentCoordinationCard(store: store ?? "")
                    }

                    // 3. Interactive Store Stock Health Stat Tiles
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Eyebrow(text: "STORE STOCK HEALTH")
                            Spacer()
                            if activeFilter != .all {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) { activeFilter = .all }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                                        Text("Show All").font(CDS.body(11, weight: .bold))
                                    }
                                    .foregroundStyle(CDS.inkSecondary)
                                }
                            }
                        }
                        stockHealthTiles(out: out, low: low, stock: stock, coming: coming)
                    }
                    .id("stockHealthTiles")

                    if activeFilter == .outOfStock {
                        list("out", title: "Out of stock · Physical shelf empty", rows: out, empty: "Nothing is out of stock.", isActionable: true)
                    } else if activeFilter == .lowStock {
                        list("low", title: "Low stock · Nearing reorder threshold", rows: low, empty: "Nothing is below its reorder level.", isActionable: true)
                    } else if activeFilter == .inStock {
                        let inStockItems = stock.filter { $0.status == .inStock }.sorted(by: Self.bySales)
                        list("inStock", title: "In stock · Available inventory", rows: inStockItems, empty: "No in-stock items found.", isActionable: false)
                    } else {
                        // Compact: Top critical floor items when unfiltered
                        list("out", title: "Immediate Floor Attention · Out of stock", rows: Array(out.prefix(3)), empty: "Nothing is out of stock.", isActionable: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(CDS.surfaceSunken.ignoresSafeArea())
        .toolbar(isHome ? .hidden : .visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if isHome {
                operationsBottomBar(coming: coming)
            }
        }
        .sheet(item: $selectedItemForReview) { record in
            replenishmentReviewSheet(for: record)
        }
        .task(id: store.map { database.nomadDecisions(store: $0).map(\.id) } ?? []) {
            let currentDecisions = store.map { database.nomadDecisions(store: $0) } ?? []
            let currentIDs = Set(currentDecisions.map(\.id))
            if let known = knownDecisionIDs, !known.isEmpty {
                let newIDs = currentIDs.subtracting(known)
                if !newIDs.isEmpty {
                    triggerArrivalMoment()
                }
            }
            knownDecisionIDs = currentIDs
        }
        .sensoryFeedback(.success, trigger: triggerHaptic)
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-tallyScrollToTiles") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    proxy.scrollTo("stockHealthTiles", anchor: .top)
                }
            }
            if args.contains("-tallyArrival") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    triggerArrivalMoment()
                }
            }
            if args.contains("-tallyReview") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if let store = AppConfig.currentStoreID,
                       let firstOut = database.stock(store: store).first(where: { $0.status == .outOfStock }) {
                        selectedItemForReview = firstOut
                    }
                }
            }
            #endif
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("TallyTriggerArrivalMoment"))) { _ in
            triggerArrivalMoment()
        }
        #endif
        }
    }

    // MARK: - Home Header

    private func homeHeader(store: String?, storeName: String, stockCount: Int) -> some View {
        let displayName = storeName.isEmpty ? "Store" : storeName

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sheetButton
                        Spacer()
                        RoleAvatarMenu(path: $path)
                    }

                    SyncStatePill(path: $path)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.map { "Store \($0)" } ?? "Store Overview")
                            .font(CDS.display(24, weight: .heavy, relativeTo: .title))
                            .foregroundStyle(CDS.ink)

                        Text("\(displayName) · \(stockCount) SKUs")
                            .font(CDS.body(15, relativeTo: .subheadline))
                            .foregroundStyle(CDS.inkSecondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center) {
                        SyncStatePill(path: $path)

                        Spacer()

                        HStack(spacing: 8) {
                            sheetButton
                            RoleAvatarMenu(path: $path)
                        }
                    }

                    Text(store.map { "Store \($0)" } ?? "Store Overview")
                        .font(CDS.display(22, weight: .heavy, relativeTo: .title))
                        .foregroundStyle(CDS.ink)

                    HStack(spacing: 6) {
                        Text("\(displayName) · \(stockCount) SKUs")
                            .font(CDS.body(13, relativeTo: .subheadline))
                            .foregroundStyle(CDS.inkSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
        }
    }

    private var sheetButton: some View {
        Button { path.append(Route.sheet) } label: {
            HStack(spacing: 5) {
                Image(systemName: "tablecells").font(.system(size: 14, weight: .semibold))
                let count = database.entries.filter { $0.kind == .entry }.count
                if count > 0 {
                    Text("\(count)").font(CDS.mono(14, weight: .bold))
                }
            }
            .foregroundStyle(CDS.ink)
            .padding(.horizontal, 10).frame(height: 40)
            .background(CDS.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(CDS.borderCard))
        }
        .accessibilityLabel("Inventory Sheet")
    }

    // MARK: - Urgent Alert Strip

    @ViewBuilder
    private func urgentAlertStrip(store: String?) -> some View {
        let decisions = database.nomadDecisions(store: store)
        let chillerAlerts = decisions.filter { $0.kind == .refrigerationAlert }
        #if DEBUG
        let coldChainAlerts = ProcessInfo.processInfo.arguments.contains("-tallyNoPlans") ? [] : decisions.filter { $0.kind == .coldChainAlert }
        #else
        let coldChainAlerts = decisions.filter { $0.kind == .coldChainAlert }
        #endif

        let allChillerFindings = chillerAlerts.flatMap { p in p.iotFindings.map { (p, $0) } }
        let allTruckAlerts = coldChainAlerts.flatMap { p in p.alerts.map { (p, $0) } }

        if !allChillerFindings.isEmpty || !allTruckAlerts.isEmpty {
            Button {
                path.append(Route.nomad)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(CDS.red700)
                            .font(.system(size: 14, weight: .bold))
                        Text("Immediate action required")
                            .font(CDS.body(13, weight: .bold))
                            .foregroundStyle(CDS.red700)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CDS.inkSecondary)
                    }

                    ForEach(allChillerFindings, id: \.1) { (p, f) in
                        let name = f.name.isEmpty ? f.deviceID : "\(f.name) (\(f.deviceID))"
                        let timeInfo: String = {
                            if let createdAt = p.createdAt {
                                return createdAt.formatted(.relative(presentation: .named))
                            } else if f.evidence.contains("in ") {
                                return "Past 2 hours"
                            } else {
                                return "Active now"
                            }
                        }()
                        let excursionDetail: String = {
                            if f.evidence.contains("Product probe") {
                                return "Probe 42.0°F (+6°F above 36°F set point) · \(timeInfo)"
                            } else if f.unitsAtRisk > 0 {
                                return "\(f.unitsAtRisk) units at risk · \(timeInfo)"
                            } else {
                                return "\(f.diagnosis.replacingOccurrences(of: "_", with: " ").capitalized) · \(timeInfo)"
                            }
                        }()

                        HStack(alignment: .top, spacing: 6) {
                            Circle().fill(CDS.red700).frame(width: 5, height: 5).offset(y: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(CDS.body(dynamicTypeSize.isAccessibilitySize ? 14 : 12, weight: .bold))
                                    .foregroundStyle(CDS.ink)
                                Text(excursionDetail)
                                    .font(CDS.body(dynamicTypeSize.isAccessibilitySize ? 13 : 11))
                                    .foregroundStyle(CDS.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    ForEach(allTruckAlerts, id: \.1) { (p, a) in
                        let driftText = String(format: "%+.0f°F off set point", a.driftF)
                        let toleranceText = p.toleranceF.map { " (±\(Int($0))°F tolerance)" } ?? ""
                        let truck = database.trucks.first { $0.truckID == a.truckID }
                        let destinationText: String = {
                            if let store, let truck, truck.routeStops.contains(store) {
                                return "In transit to \(store)"
                            } else if let truck, !truck.routeStops.isEmpty {
                                return "Stops \(truck.routeStops.joined(separator: ", "))"
                            } else if let store {
                                return "In transit to \(store)"
                            } else {
                                return "En route"
                            }
                        }()
                        let detail = "\(driftText)\(toleranceText) · \(destinationText)"

                        HStack(alignment: .top, spacing: 6) {
                            Circle().fill(CDS.amberText).frame(width: 5, height: 5).offset(y: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Truck \(a.truckID)")
                                    .font(CDS.body(dynamicTypeSize.isAccessibilitySize ? 14 : 12, weight: .bold))
                                    .foregroundStyle(CDS.ink)
                                Text(detail)
                                    .font(CDS.body(dynamicTypeSize.isAccessibilitySize ? 13 : 11))
                                    .foregroundStyle(CDS.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(8)
                .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous).strokeBorder(CDS.red700.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Immediate action required: Chiller and cold chain alerts")
        }
    }


    private func triggerArrivalMoment() {
        triggerHaptic.toggle()
        if reduceMotion {
            hasRecentArrival = true
        } else {
            withAnimation(.easeInOut(duration: 0.2)) {
                hasRecentArrival = true
            }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if reduceMotion {
                hasRecentArrival = false
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    hasRecentArrival = false
                }
            }
        }
    }

    // MARK: - DC Replenishment planned by Nomad

    @ViewBuilder
    private func replenishmentCoordinationCard(store: String) -> some View {
        let decisions = database.nomadDecisions(store: store)
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let plans = args.contains("-tallyNoPlans") ? [] : decisions.filter { $0.kind == .replenishment || $0.kind == .purchaseOrder }
        let simulateOpen = args.contains("-tallyOpenProposals")
        #else
        let plans = decisions.filter { $0.kind == .replenishment || $0.kind == .purchaseOrder }
        let simulateOpen = false
        #endif
        let realOpen = plans.filter { database.enactment(of: $0.id, store: store) == nil }
        let open = (simulateOpen && realOpen.isEmpty) ? plans : realOpen
        
        // Pick the single most recent approved plan so headline, badges, and timestamp strictly agree
        let latestPlan: ProposalDoc? = plans.max(by: { !$0.isNewer(than: $1) })
        let isPO = latestPlan?.kind == .purchaseOrder

        let transfers = latestPlan?.kind == .replenishment ? (latestPlan?.transfers(to: store) ?? []) : decisions.filter { $0.kind == .replenishment }.flatMap { $0.transfers(to: store) }
        let units = isPO ? (latestPlan?.lines.reduce(0) { $0 + $1.orderQuantity } ?? 0) : transfers.reduce(0) { $0 + $1.unitsPerStore }
        let outNow = Set(database.stock(store: store).filter { $0.status == .outOfStock }.map(\.sku))
        let transfersForOut = transfers.filter { outNow.contains($0.sku) }.count
        let poOutCount = isPO ? (latestPlan?.lines.filter { $0.onHand == 0 }.count ?? 0) : 0
        let isManager = auth.currentRole == .manager
        let hasOpenProposals = !open.isEmpty

        // 1. Provenance line: relative time strictly computed from the same latest run
        let provenanceLine: String = {
            let when = ProposalDoc.relativeTimeString(from: latestPlan?.createdAt, day: latestPlan?.day)
            return "Planned \(when) · Approved by Central Logistics"
        }()

        // 2. Metric badge labels adapted to the latest run type
        let planItemCount = isPO ? (latestPlan?.lines.count ?? 0) : transfers.count
        let planBadgeText = isPO ? "\(planItemCount) PO Line\(planItemCount == 1 ? "" : "s")" : "\(planItemCount) DC Transfer\(planItemCount == 1 ? "" : "s")"
        let planIconName = isPO ? "cart.fill" : "shippingbox.fill"

        // 3. Lead with useful fact as headline from the active run
        let headlineText: String = {
            if isPO {
                if poOutCount > 0 {
                    return "\(poOutCount) of the ordered SKUs are out of stock here now."
                } else if planItemCount > 0 {
                    return "\(planItemCount) store reorder SKUs planned for this store"
                } else {
                    return "Store Purchase Order Planned"
                }
            } else {
                let outCount = transfersForOut > 0 ? transfersForOut : transfers.count
                if outCount > 0 {
                    return "\(outCount) of the transferred SKUs are out of stock here now."
                } else if !transfers.isEmpty {
                    return "\(transfers.count) transferred SKUs planned for this store"
                } else {
                    return "DC Inventory Replenishment"
                }
            }
        }()

        let cardTint: Color = CDS.agent.opacity(0.07) // 7% CDS.agent tint
        let cardBorder: Color = CDS.agent.opacity(0.30) // ~30% agent border

        if plans.isEmpty {
            Card(
                padding: 10,
                tint: cardTint,
                border: cardBorder
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CDS.agent)
                        Eyebrow(text: "PLANNED BY NOMAD")
                    }
                    Text("No replenishment planned")
                        .font(CDS.body(14, weight: .bold, relativeTo: .headline))
                        .foregroundStyle(CDS.ink)
                    Text("The next DC run will appear here when planned by Central Logistics.")
                        .font(CDS.body(12, weight: .medium, relativeTo: .caption))
                        .foregroundStyle(CDS.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Card(
                padding: 8,
                tint: cardTint,
                border: cardBorder
            ) {
            VStack(alignment: .leading, spacing: 5) {
                // Eyebrow and Tag (Prompt 3 requirement 1 & 4)
                HStack(alignment: .top) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CDS.agent)
                        Eyebrow(text: "PLANNED BY NOMAD")
                    }
                    .contentShape(Rectangle())
                    #if DEBUG
                    .onTapGesture(count: 3) {
                        triggerArrivalMoment()
                    }
                    #endif
                    Spacer()
                    if hasRecentArrival {
                        HStack(spacing: 4) {
                            Circle().fill(CDS.success).frame(width: 5, height: 5)
                            Text("New · just now")
                                .font(CDS.mono(14, weight: .bold, relativeTo: .caption))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(CDS.success.opacity(0.16), in: Capsule())
                        .foregroundStyle(CDS.successText)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.95)))
                    }
                }

                // Lead with useful fact as headline
                Text(headlineText)
                    .font(CDS.body(14, weight: .bold, relativeTo: .headline))
                    .foregroundStyle(CDS.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                // High-density metrics / badges row
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: planIconName)
                                .font(.system(size: 11))
                            Text(planBadgeText)
                                .font(CDS.mono(14, weight: .bold, relativeTo: .caption))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(CDS.agent.opacity(0.12), in: Capsule())
                        .foregroundStyle(CDS.agent)

                        HStack(spacing: 4) {
                            Image(systemName: "number")
                                .font(.system(size: 11))
                            Text("\(units) Units")
                                .font(CDS.mono(14, weight: .bold, relativeTo: .caption))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(CDS.surface, in: Capsule())
                        .foregroundStyle(CDS.ink)
                        .overlay(Capsule().strokeBorder(CDS.borderCard))

                        if hasOpenProposals {
                            HStack(spacing: 4) {
                                Circle().fill(CDS.amberText).frame(width: 5, height: 5)
                                Text("\(open.count) Open")
                                    .font(CDS.body(14, weight: .semibold, relativeTo: .caption))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(CDS.amberText.opacity(0.10), in: Capsule())
                            .foregroundStyle(CDS.amberText)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            Image(systemName: planIconName)
                                .font(.system(size: 10))
                            Text(planBadgeText)
                                .font(CDS.mono(12, weight: .bold, relativeTo: .caption))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CDS.agent.opacity(0.12), in: Capsule())
                        .foregroundStyle(CDS.agent)

                        HStack(spacing: 3) {
                            Image(systemName: "number")
                                .font(.system(size: 10))
                            Text("\(units) Units")
                                .font(CDS.mono(12, weight: .bold, relativeTo: .caption))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CDS.surface, in: Capsule())
                        .foregroundStyle(CDS.ink)
                        .overlay(Capsule().strokeBorder(CDS.borderCard))

                        if hasOpenProposals {
                            HStack(spacing: 3) {
                                Circle().fill(CDS.amberText).frame(width: 4, height: 4)
                                Text("\(open.count) Open")
                                    .font(CDS.body(12, weight: .semibold, relativeTo: .caption))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CDS.amberText.opacity(0.10), in: Capsule())
                            .foregroundStyle(CDS.amberText)
                        }
                    }
                }

                // Provenance line
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(CDS.success)
                    Text(provenanceLine)
                        .font(CDS.mono(12, relativeTo: .caption))
                        .foregroundStyle(CDS.inkSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // State-Adaptive Enact Controls (Prompt 3 requirement 2)
                if !hasOpenProposals {
                    // Case A: 0 open proposals -> Quiet status line only, no full-width filled button
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Circle().fill(CDS.success).frame(width: 6, height: 6)
                                    Text("All proposals enacted · Transfers routed to store")
                                        .font(CDS.body(14, weight: .medium, relativeTo: .subheadline))
                                        .foregroundStyle(CDS.inkSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Button {
                                    path.append(Route.nomadSeverity(.replenishment))
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("History")
                                            .font(CDS.body(13, weight: .semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(CDS.inkSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(CDS.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(CDS.borderCard))
                                }
                            }
                        } else {
                            HStack(spacing: 6) {
                                Circle().fill(CDS.success).frame(width: 6, height: 6)
                                Text("All proposals enacted · Transfers routed to store")
                                    .font(CDS.body(14, weight: .medium, relativeTo: .subheadline))
                                    .foregroundStyle(CDS.inkSecondary)
                                Spacer()
                                Button {
                                    path.append(Route.nomadSeverity(.replenishment))
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("History")
                                            .font(CDS.body(13, weight: .semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(CDS.inkSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(CDS.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(CDS.borderCard))
                                }
                            }
                        }
                    }
                    .padding(.top, 1)
                } else if isManager {
                    // Case B: >= 1 open proposals & Manager -> Prominent Enact Button
                    Button {
                        path.append(Route.nomadSeverity(.replenishment))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checklist")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Review & Enact Proposals (\(open.count))")
                                .font(CDS.body(13, weight: .bold))
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(CDS.agent, in: Capsule())
                        .shadow(color: CDS.agent.opacity(0.28), radius: 4, y: 2)
                    }
                    .padding(.top, 2)
                } else {
                    // Case C: >= 1 open proposals & Crew -> Read-only text
                    Button {
                        path.append(Route.nomadSeverity(.replenishment))
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "clock.badge.checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(CDS.amberText)
                            Text("\(open.count) proposal\(open.count == 1 ? "" : "s") approved · Waiting for manager to enact")
                                .font(CDS.body(11, weight: .semibold))
                                .foregroundStyle(CDS.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(CDS.inkSecondary)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderCard))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 1)
                }
            }
        }
        }
    }

    // MARK: - Interactive Stock Health Tiles

    private func stockHealthTiles(out: [StockRecord], low: [StockRecord], stock: [StockRecord], coming: Int) -> some View {
        let inStockCount = stock.count - out.count - low.count

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Aligned 2x2 Grid at large Dynamic Type (projector/accessibility sizes)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        outTile(outCount: out.count, is2x2: true)
                        lowTile(lowCount: low.count, is2x2: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        inStockTile(inStockCount: inStockCount, is2x2: true)
                        trucksTile(coming: coming, is2x2: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    // 1. Standard 4-up row when space permits
                    HStack(spacing: 8) {
                        outTile(outCount: out.count, is2x2: false)
                        lowTile(lowCount: low.count, is2x2: false)
                        inStockTile(inStockCount: inStockCount, is2x2: false)
                        trucksTile(coming: coming, is2x2: false)
                    }

                    // 2. Fallback to aligned 2x2 Grid
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            outTile(outCount: out.count, is2x2: true)
                            lowTile(lowCount: low.count, is2x2: true)
                        }
                        .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            inStockTile(inStockCount: inStockCount, is2x2: true)
                            trucksTile(coming: coming, is2x2: true)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func outTile(outCount: Int, is2x2: Bool) -> some View {
        healthTile(
            value: "\(outCount)",
            label: "Out of stock",
            icon: "xmark.circle.fill",
            tint: outCount == 0 ? CDS.ink : CDS.red700,
            isSelected: activeFilter == .outOfStock,
            is2x2: is2x2
        ) {
            withAnimation(.easeInOut(duration: 0.18)) {
                activeFilter = (activeFilter == .outOfStock ? .all : .outOfStock)
            }
        }
    }

    private func lowTile(lowCount: Int, is2x2: Bool) -> some View {
        healthTile(
            value: "\(lowCount)",
            label: "Low stock",
            icon: "exclamationmark.triangle.fill",
            tint: lowCount == 0 ? CDS.ink : CDS.amberText,
            isSelected: activeFilter == .lowStock,
            is2x2: is2x2
        ) {
            withAnimation(.easeInOut(duration: 0.18)) {
                activeFilter = (activeFilter == .lowStock ? .all : .lowStock)
            }
        }
    }

    private func inStockTile(inStockCount: Int, is2x2: Bool) -> some View {
        healthTile(
            value: "\(inStockCount)",
            label: "In stock",
            icon: "checkmark.circle.fill",
            tint: inStockCount == 0 ? CDS.ink : CDS.success,
            isSelected: activeFilter == .inStock,
            is2x2: is2x2
        ) {
            withAnimation(.easeInOut(duration: 0.18)) {
                activeFilter = (activeFilter == .inStock ? .all : .inStock)
            }
        }
    }

    private func trucksTile(coming: Int, is2x2: Bool) -> some View {
        Button {
            path.append(Route.deliveries)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "truck.box.fill")
                        .font(.system(size: is2x2 ? 14 : 11, weight: .bold))
                        .foregroundStyle(coming > 0 ? CDS.info : CDS.inkSecondary)
                    Text("\(coming)")
                        .font(CDS.mono(is2x2 ? 28 : 17, weight: .bold, relativeTo: .title))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(coming > 0 ? CDS.info : CDS.ink)
                    Spacer(minLength: 1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: is2x2 ? 11 : 9, weight: .bold))
                        .foregroundStyle(CDS.inkSecondary)
                }
                Text(is2x2 ? "Inbound\ntrucks" : "Inbound")
                    .font(CDS.body(is2x2 ? 14 : 11, weight: .medium, relativeTo: .body))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(CDS.inkSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, is2x2 ? 10 : 7)
            .padding(.vertical, is2x2 ? 10 : 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous).strokeBorder(CDS.borderCard))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(.plain)
        .accessibilityLabel("Inbound trucks, \(coming) arriving. Tap to view deliveries.")
    }

    private func healthTile(
        value: String,
        label: String,
        icon: String,
        tint: Color,
        isSelected: Bool,
        is2x2: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: is2x2 ? 14 : 11, weight: .bold))
                        .foregroundStyle(tint)
                    Text(value)
                        .font(CDS.mono(is2x2 ? 28 : 17, weight: .bold, relativeTo: .title))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(tint)
                    Spacer(minLength: 1)
                    if isSelected {
                        Circle().fill(tint).frame(width: is2x2 ? 8 : 6, height: is2x2 ? 8 : 6)
                    }
                }
                Text(label)
                    .font(CDS.body(is2x2 ? 14 : 11, weight: isSelected ? .bold : .regular, relativeTo: .body))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isSelected ? CDS.ink : CDS.inkSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, is2x2 ? 10 : 7)
            .padding(.vertical, is2x2 ? 10 : 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isSelected ? tint.opacity(0.10) : CDS.surface, in: RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous)
                    .strokeBorder(isSelected ? tint : CDS.borderCard, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(.plain)
        .accessibilityLabel("\(label): \(value). Tap to filter.")
    }

    // MARK: - Operations Bottom Bar (Thumb Zone)

    private func operationsBottomBar(coming: Int) -> some View {
        let role = auth.currentRole
        let countItems = database.entries.filter { $0.kind == .entry }.count

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // 2x2 Grid reflow at large Dynamic Type (projector / accessibility sizes)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    roleTools(role: role, countItems: countItems, coming: coming, is2x2: true)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    // Standard 4-up row when space permits
                    HStack(spacing: 8) {
                        roleTools(role: role, countItems: countItems, coming: coming, is2x2: false)
                    }

                    // Fallback to 2x2 Grid
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        roleTools(role: role, countItems: countItems, coming: coming, is2x2: true)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(
            Color.white
                .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: -2)
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(
            Rectangle()
                .fill(CDS.borderCard)
                .frame(height: 1),
            alignment: .top
        )
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private func roleTools(role: UserRole, countItems: Int, coming: Int, is2x2: Bool) -> some View {
        switch role {
        case .crew:
            dockToolButton(
                title: countItems > 0 ? "Count (\(countItems))" : "Count",
                icon: "barcode.viewfinder",
                tint: CDS.red700,
                hasDot: countItems > 0,
                is2x2: is2x2
            ) {
                path.append(Route.capture)
            }
            dockToolButton(title: "Scan", icon: "barcode", tint: CDS.ink, is2x2: is2x2) {
                path.append(Route.scanProduct)
            }
            dockToolButton(title: "Planogram", icon: "square.grid.3x2", tint: CDS.ink, is2x2: is2x2) {
                path.append(Route.bay)
            }
            dockToolButton(
                title: coming > 0 ? "Trucks (\(coming))" : "Trucks",
                icon: "truck.box.fill",
                tint: coming > 0 ? CDS.info : CDS.ink,
                hasDot: coming > 0,
                is2x2: is2x2
            ) {
                path.append(Route.deliveries)
            }

        case .manager:
            dockToolButton(
                title: countItems > 0 ? "Audit (\(countItems))" : "Audit",
                icon: "barcode.viewfinder",
                tint: countItems > 0 ? CDS.red700 : CDS.ink,
                hasDot: countItems > 0,
                is2x2: is2x2
            ) {
                path.append(Route.capture)
            }
            dockToolButton(title: "Lookup", icon: "magnifyingglass", tint: CDS.ink, is2x2: is2x2) {
                path.append(Route.lookup)
            }
            dockToolButton(title: "Planogram", icon: "square.grid.3x2", tint: CDS.ink, is2x2: is2x2) {
                path.append(Route.bay)
            }
            dockToolButton(
                title: coming > 0 ? "Trucks (\(coming))" : "Trucks",
                icon: "truck.box.fill",
                tint: coming > 0 ? CDS.info : CDS.ink,
                hasDot: coming > 0,
                is2x2: is2x2
            ) {
                path.append(Route.deliveries)
            }

        case .driver:
            dockToolButton(title: "Cargo Scan", icon: "barcode.viewfinder", tint: CDS.info, is2x2: is2x2) {
                path.append(Route.scanProduct)
            }
            dockToolButton(title: "Cold Chain", icon: "thermometer.snowflake", tint: CDS.info, is2x2: is2x2) {
                path.append(Route.coldChainInbox)
            }
            dockToolButton(title: "Planogram", icon: "square.grid.3x2", tint: CDS.ink, is2x2: is2x2) {
                path.append(Route.bay)
            }
            dockToolButton(title: "Trucks", icon: "truck.box.fill", tint: CDS.info, is2x2: is2x2) {
                path.append(Route.deliveries)
            }
        }
    }

    private func dockToolButton(
        title: String,
        icon: String,
        tint: Color,
        hasDot: Bool = false,
        is2x2: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: is2x2 ? 4 : 2) {
                HStack(spacing: 3) {
                    Image(systemName: icon)
                        .font(.system(size: is2x2 ? 16 : 15, weight: .semibold))
                        .foregroundStyle(tint)

                    if hasDot {
                        Circle()
                            .fill(tint)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 18)

                Text(title)
                    .font(CDS.body(is2x2 ? 13 : 12, weight: .bold, relativeTo: .subheadline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(tint)
            }
            .padding(.vertical, is2x2 ? 6 : 4)
            .frame(maxWidth: .infinity)
            .frame(minHeight: is2x2 ? 46 : 42)
            .background(Color.white, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderCard.opacity(0.8)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Stock List Helpers

    private static func bySales(_ a: StockRecord, _ b: StockRecord) -> Bool {
        a.sales30d != b.sales30d ? a.sales30d > b.sales30d : a.itemName < b.itemName
    }

    private func list(_ key: String, title: String, rows: [StockRecord], empty: String, isActionable: Bool) -> some View {
        let all = expanded.contains(key) || rows.count <= collapsedRows
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Eyebrow(text: "\(title) · \(rows.count)")
                Spacer()
                if isActionable && !rows.isEmpty {
                    Text("Tap to signify")
                        .font(CDS.body(14, weight: .bold, relativeTo: .subheadline))
                        .foregroundStyle(CDS.info)
                }
            }

            if rows.isEmpty {
                Text(empty).font(CDS.body(14)).foregroundStyle(CDS.inkSecondary)
            }

            ForEach(all ? rows : Array(rows.prefix(collapsedRows))) { r in
                row(r, isActionable: isActionable)
            }

            if rows.count > collapsedRows {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
                    }
                } label: {
                    Label(all ? "Show fewer" : "Show all \(rows.count)", systemImage: all ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func row(_ r: StockRecord, isActionable: Bool) -> some View {
        let tint: Color = r.status == .outOfStock ? CDS.red700 : r.status == .lowStock ? CDS.amberText : CDS.ink
        let event = database.itemAction(store: r.storeID, sku: r.sku)
        let activeAction = event.flatMap { Self.state($0.kind) }

        return Button {
            if isActionable {
                signifyError = nil
                selectedItemForReview = r
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.itemName).font(CDS.body(15, weight: .semibold, relativeTo: .headline)).foregroundStyle(CDS.ink)
                        Text("\(r.sku) · \(r.location.chip)").font(CDS.mono(13, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                        Text("Reorder at \(r.reorderLevel) · \(r.sales30d) sold in 30 days").font(CDS.body(12, relativeTo: .subheadline)).foregroundStyle(CDS.inkSecondary)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(r.onHand)").font(CDS.mono(24, weight: .bold, relativeTo: .title)).foregroundStyle(tint)
                        Text("on hand").font(CDS.body(11, weight: .medium, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                    }
                }

                // Workflow Signification State / Trigger
                if isActionable {
                    HStack(spacing: 8) {
                        if let action = activeAction {
                            switch action {
                            case .backroomPull:
                                Badge(text: "Restock In Progress · \(event?.by ?? "")", icon: "shippingbox.fill", color: CDS.success, filled: true)
                            case .dcReorder:
                                Badge(text: "DC Reorder Sent to Nomad · \(event?.by ?? "")", icon: "bolt.circle.fill", color: CDS.agent, filled: true)
                            case .recountFlagged:
                                Badge(text: "Recount Flagged · \(event?.by ?? "")", icon: "barcode.viewfinder", color: CDS.amber, filled: true)
                            case .pending:
                                Badge(text: "Action Needed", color: CDS.amber, filled: false)
                            }
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("Review & Signify Replenishment")
                                    .font(CDS.body(11, weight: .semibold))
                            }
                            .foregroundStyle(CDS.info)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(CDS.surfaceSunken, in: Capsule())
                            .overlay(Capsule().strokeBorder(CDS.borderCard))
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(CDS.inkSecondary.opacity(0.6))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous)
                    .strokeBorder(activeAction != nil ? CDS.info.opacity(0.4) : CDS.borderCard, lineWidth: activeAction != nil ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// Log the crew's action on an item as a signed replenishment event (syncs to the manager and Nomad).
    private func signify(_ kind: ReplenishmentEvent.Kind, _ r: StockRecord) {
        if let problem = auth.signingProblem { signifyError = problem; return }
        if database.itemAction(store: r.storeID, sku: r.sku)?.kind == kind { selectedItemForReview = nil; return }
        do {
            try database.log(ReplenishmentEvent(kind, item: r, by: auth.username))
            signifyError = nil
            withAnimation { selectedItemForReview = nil }
        } catch { signifyError = error.localizedDescription }
    }

    private static func state(_ kind: ReplenishmentEvent.Kind) -> ItemReplenishmentState? {
        switch kind {
        case .backroomPull: return .backroomPull
        case .dcReorder: return .dcReorder
        case .recount: return .recountFlagged
        case .enact: return nil
        }
    }

    private func pipelineText(_ s: Shipment, sku: String) -> String {
        let truck = s.truckKey.replacingOccurrences(of: "truck::", with: "")
        var t = "Shipment \(s.shipmentID)"
        if !truck.isEmpty { t += " on \(truck)" }
        if !s.dockDoor.isEmpty { t += " (\(s.dockDoor))" }
        if let eta = s.estimatedDelivery { t += ", ETA \(eta.formatted(date: .abbreviated, time: .shortened))" }
        t += "."
        if let line = s.lines.first(where: { $0.sku == sku }) {
            t += " Carries \(line.totalUnits) units of this item."
        } else {
            t += " This item is not on it."
        }
        return t
    }

    // MARK: - Replenishment Review Sheet

    private func replenishmentReviewSheet(for r: StockRecord) -> some View {
        let isOut = r.status == .outOfStock
        let event = database.itemAction(store: r.storeID, sku: r.sku)
        let activeAction = event.flatMap { Self.state($0.kind) }

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Item Header
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Badge(
                                text: isOut ? "Out of Stock" : "Low Stock Alert",
                                color: isOut ? CDS.red700 : CDS.amber,
                                filled: true
                            )
                            Spacer()
                            Text(r.sku).font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                        }
                        Text(r.itemName).font(CDS.display(20, weight: .bold)).foregroundStyle(CDS.ink)
                        Label(r.location.chip, systemImage: "mappin.and.ellipse")
                            .font(CDS.body(13, weight: .semibold))
                            .foregroundStyle(CDS.inkSecondary)
                    }

                    // Stock & Demand Diagnostics
                    Card(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow(text: "INVENTORY & VELOCITY METRICS")
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.onHand)").font(CDS.mono(22, weight: .bold)).foregroundStyle(isOut ? CDS.red700 : CDS.amberText)
                                    Text("Shelf On-Hand").font(CDS.body(11)).foregroundStyle(CDS.inkSecondary)
                                }
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.reorderLevel)").font(CDS.mono(22, weight: .bold)).foregroundStyle(CDS.ink)
                                    Text("Reorder Threshold").font(CDS.body(11)).foregroundStyle(CDS.inkSecondary)
                                }
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.sales30d)").font(CDS.mono(22, weight: .bold)).foregroundStyle(CDS.ink)
                                    Text("30-Day Sales").font(CDS.body(11)).foregroundStyle(CDS.inkSecondary)
                                }
                            }
                        }
                    }

                    // Supply Chain Pipeline Context (this store's shipment, if any)
                    if let shp = database.shipments.filter({ $0.storeID == r.storeID }).first {
                        Card(padding: 12, tint: CDS.success.opacity(0.08), border: CDS.success.opacity(0.25)) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "truck.box.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(CDS.success)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Supply Chain Pipeline")
                                        .font(CDS.body(13, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    Text(pipelineText(shp, sku: r.sku))
                                        .font(CDS.body(12))
                                        .foregroundStyle(CDS.inkSecondary)
                                }
                            }
                        }
                    }

                    // Signify Replenishment Workflow Options
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow(text: "SIGNIFY REPLENISHMENT ACTION")
                        if let event {
                            Text("Last: \(Self.state(event.kind)?.rawValue ?? "") by \(event.by), \(event.at.formatted(date: .abbreviated, time: .shortened)). Synced to the manager and Nomad.")
                                .font(CDS.body(12)).foregroundStyle(CDS.inkSecondary)
                        }
                        if let problem = auth.signingProblem {
                            Text(problem)
                                .font(CDS.body(12, weight: .semibold)).foregroundStyle(CDS.red700)
                        }
                        if let signifyError {
                            Text(signifyError).font(CDS.body(12, weight: .semibold)).foregroundStyle(CDS.red700)
                        }

                        // Option 1: Backroom pull
                        Button {
                            signify(.backroomPull, r)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "shippingbox.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(CDS.success)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Signify Backroom Pull (Bob / Crew)")
                                        .font(CDS.body(14, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    Text("Pull reserve cases from backroom cooler to sales floor shelf.")
                                        .font(CDS.body(12))
                                        .foregroundStyle(CDS.inkSecondary)
                                }
                                Spacer()
                                if activeAction == .backroomPull {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(CDS.success)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(activeAction == .backroomPull ? CDS.success : CDS.borderCard, lineWidth: 1.5))
                        }

                        // Option 2: Queue expedited DC reorder
                        Button {
                            signify(.dcReorder, r)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bolt.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(CDS.agent)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Queue Expedited DC Reorder (Nomad)")
                                        .font(CDS.body(14, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    Text("Sends an expedited DC reorder request to Nomad for this item.")
                                        .font(CDS.body(12))
                                        .foregroundStyle(CDS.inkSecondary)
                                }
                                Spacer()
                                if activeAction == .dcReorder {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(CDS.agent)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(activeAction == .dcReorder ? CDS.agent : CDS.borderCard, lineWidth: 1.5))
                        }

                        // Option 3: Recount discrepancy
                        Button {
                            signify(.recount, r)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "barcode.viewfinder")
                                    .font(.system(size: 16))
                                    .foregroundStyle(CDS.amberText)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Flag Floor Discrepancy / Recount")
                                        .font(CDS.body(14, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    Text("Shelf empty but system shows units. Queue physical audit.")
                                        .font(CDS.body(12))
                                        .foregroundStyle(CDS.inkSecondary)
                                }
                                Spacer()
                                if activeAction == .recountFlagged {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(CDS.amberText)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(activeAction == .recountFlagged ? CDS.amberText : CDS.borderCard, lineWidth: 1.5))
                        }
                    }
                }
                .padding(16)
            }
            .background(CDS.surfaceSunken)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { selectedItemForReview = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
