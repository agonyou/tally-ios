//  NomadView.swift
//  Nomad's decisions for this store, as approved in Nomad: the purchase order, transfers from
//  the DC, count-check findings and cold-chain alerts. They arrive through sync seconds after a
//  manager approves them. Read-only: the phone shows them; nothing here changes a count.

import SwiftUI

enum NomadSeverity: String, CaseIterable, Identifiable {
    case all = "All"
    case critical = "Critical"
    case warning = "Warning"
    case replenishment = "Replenishment"
    case attention = "Attention"
    case handled = "Handled"
    case operations = "Operations"

    var id: String { rawValue }
}

enum NomadAssignee: String, CaseIterable, Identifiable {
    case all = "All Roles"
    case bob = "Bob (Crew)"
    case marcus = "Marcus (Driver)"
    case manager = "Manager"

    var id: String { rawValue }
}

struct ManualFloorReport: Identifiable, Hashable {
    var id: String
    var author: String
    var location: String
    var issue: String
    var timestamp: String
    var isAcknowledged: Bool = false
}

struct NomadView: View {
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState

    /// Filter by severity / urgency
    @State private var selectedSeverity: NomadSeverity
    /// Filter by assigned stakeholder
    @State private var selectedAssignee: NomadAssignee = .all
    @State private var didPickRole = false

    /// Interactive state tracking proposals enacted by store staff, keeping agents coordinated
    /// Why the last enact did not save.
    @State private var enactError: String?

    /// Non-automated manual reports logged by store crew (Bob)
    @State private var manualReports: [ManualFloorReport] = [
        ManualFloorReport(
            id: "manual-001",
            author: "Bob (Store Crew)",
            location: "Dairy Display Bay 3",
            issue: "Gasket seal torn on glass reach-in door; physical moisture condensation forming on shelf.",
            timestamp: "Today · 10:14 AM",
            isAcknowledged: false
        )
    ]
    @State private var showingReportSheet = false
    @State private var newReportLocation = "Aisle 4 · Shelf 2"
    @State private var newReportIssue = ""

    /// Expanded state for multi-item lists (PO lines, transfers, findings)
    @State private var expanded: Set<String> = []
    /// Expanded state for deep investigation details (diagnostic evidence, raw telemetry, impact)
    @State private var investigated: Set<String> = []

    init(initialSeverity: NomadSeverity? = nil) {
        _selectedSeverity = State(initialValue: initialSeverity ?? .all)
    }

    /// DEBUG `-tallyNomadExpanded`: every list starts in full. Used for screenshots.
    private let startExpanded: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-tallyNomadExpanded")
        #else
        return false
        #endif
    }()

    var body: some View {
        let store = AppConfig.currentStoreID
        let decisions = database.nomadDecisions(store: store)
        let counts = computeCounts(decisions, store: store)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Screen Title & Interactive Filters
                header(store: store, counts: counts)
                if let enactError {
                    Text(enactError).font(CDS.body(12, weight: .semibold)).foregroundStyle(CDS.red700)
                }

                if decisions.isEmpty && manualReports.isEmpty {
                    ContentUnavailableCompat(
                        title: "Nothing approved yet", systemImage: "checkmark.seal",
                        message: store == nil
                            ? "Set your crew to your store (like store-001) in Model & sync to see its orders and transfers."
                            : "Purchase orders, transfers and alerts appear here when a manager approves them in Nomad.")
                }

                // Decision Cards (filtered by selectedSeverity and selectedAssignee)
                VStack(alignment: .leading, spacing: 14) {
                    // Manual Crew Floor Reports
                    ForEach(manualReports) { r in
                        manualReportCard(r)
                    }

                    ForEach(decisions) { p in
                        decisionCard(p, store: store)
                    }
                }
            }
            .padding(16)
        }
        .background(CDS.surfaceSunken.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingReportSheet) {
            reportIssueSheet
        }
        .onAppear {
            if !didPickRole { selectedAssignee = myRole; didPickRole = true }
        }
    }

    // MARK: - Header & Interactive Filters

    private func header(store: String?, counts: [NomadSeverity: Int]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeader(title: "Nomad", subtitle: store.map { "Decisions for \($0)" } ?? "Decisions approved in Nomad")

            // Active Role Perspective Banner (Interactive Role Switcher)
            Button {
                auth.isRolePickerPresented = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Image(systemName: auth.isAdmin ? "briefcase.fill" : (myRole == .marcus ? "truck.box.fill" : "person.badge.shield.checkmark.fill"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(auth.isAdmin ? CDS.ink : (myRole == .marcus ? CDS.info : CDS.amberText))
                        Text("Role: \(myRole == .all ? (auth.username.isEmpty ? "Store Manager" : auth.username) : myRole.rawValue)")
                            .font(CDS.body(14, weight: .bold, relativeTo: .subheadline))
                            .foregroundStyle(CDS.ink)
                        Spacer()
                        Text(auth.isAdmin ? "Full Oversight · Can Enact & Respond" : (myRole == .marcus ? "In Transit · Cold Chain" : "Floor Execution · Can Acknowledge & Report"))
                            .font(CDS.body(12))
                            .foregroundStyle(CDS.inkSecondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(CDS.inkSecondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: auth.isAdmin ? "briefcase.fill" : (myRole == .marcus ? "truck.box.fill" : "person.badge.shield.checkmark.fill"))
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(auth.isAdmin ? CDS.ink : (myRole == .marcus ? CDS.info : CDS.amberText))
                            Text("Role: \(myRole == .all ? (auth.username.isEmpty ? "Store Manager" : auth.username) : myRole.rawValue)")
                                .font(CDS.body(15, weight: .bold, relativeTo: .subheadline))
                                .foregroundStyle(CDS.ink)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CDS.inkSecondary)
                        }
                        Text(auth.isAdmin ? "Full Oversight · Can Enact & Respond" : (myRole == .marcus ? "In Transit · Cold Chain" : "Floor Execution · Can Acknowledge & Report"))
                            .font(CDS.body(13, relativeTo: .footnote))
                            .foregroundStyle(CDS.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(CDS.borderCard))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Current role: \(myRole.rawValue). Tap to change role.")

            // Severity Filter Row
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    severityPill(.all, count: counts[.all] ?? 0, color: CDS.ink)
                    if (counts[.critical] ?? 0) > 0 {
                        severityPill(.critical, count: counts[.critical] ?? 0, color: CDS.red700)
                    }
                    if (counts[.warning] ?? 0) > 0 {
                        severityPill(.warning, count: counts[.warning] ?? 0, color: CDS.amberText)
                    }
                    if (counts[.replenishment] ?? 0) > 0 {
                        severityPill(.replenishment, count: counts[.replenishment] ?? 0, color: CDS.agent)
                    }
                    if (counts[.attention] ?? 0) > 0 {
                        severityPill(.attention, count: counts[.attention] ?? 0, color: CDS.info)
                    }
                    if (counts[.handled] ?? 0) > 0 {
                        severityPill(.handled, count: counts[.handled] ?? 0, color: CDS.success)
                    }
                    if (counts[.operations] ?? 0) > 0 {
                        severityPill(.operations, count: counts[.operations] ?? 0, color: CDS.inkSecondary)
                    }
                }
            }

            // Role / Stakeholder Filter Row & Floor Report Action
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(NomadAssignee.allCases) { role in
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    selectedAssignee = role
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: roleIcon(role))
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(role.rawValue)
                                        .font(CDS.body(14, weight: .semibold, relativeTo: .subheadline))
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .foregroundStyle(selectedAssignee == role ? .white : CDS.ink)
                                .background(selectedAssignee == role ? CDS.ink : CDS.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(selectedAssignee == role ? .clear : CDS.borderCard))
                            }
                        }
                    }
                }

                // If crew / Bob or all: button to report non-automated floor findings
                Button {
                    showingReportSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Report floor observation")
                            .font(CDS.body(14, weight: .semibold, relativeTo: .subheadline))
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 13))
                    }
                    .foregroundStyle(CDS.amberText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(CDS.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(CDS.amberSoft))
                }
            }
        }
    }

    private func severityPill(_ severity: NomadSeverity, count: Int, color: Color) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedSeverity = severity
            }
        } label: {
            HStack(spacing: 5) {
                if severity == .critical {
                    Circle().fill(selectedSeverity == severity ? .white : CDS.red700).frame(width: 7, height: 7)
                } else if severity == .warning {
                    Circle().fill(selectedSeverity == severity ? .white : CDS.amberText).frame(width: 7, height: 7)
                } else if severity == .handled {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                }
                Text("\(severity.rawValue) (\(count))")
                    .font(CDS.body(14, weight: .semibold, relativeTo: .subheadline))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(selectedSeverity == severity ? .white : color)
            .background(selectedSeverity == severity ? color : color.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(selectedSeverity == severity ? .clear : color.opacity(0.20)))
        }
    }

    private func roleIcon(_ role: NomadAssignee) -> String {
        switch role {
        case .all: return "person.3.fill"
        case .bob: return "person.badge.shield.checkmark.fill"
        case .marcus: return "truck.box.fill"
        case .manager: return "briefcase.fill"
        }
    }

    /// The signed-in user's role; the role filter starts on it.
    private var myRole: NomadAssignee {
        switch auth.username.lowercased() {
        case AppConfig.managerUsername.lowercased(): return .manager
        case "bob": return .bob
        case "marcus": return .marcus
        default: return .all
        }
    }

    // MARK: - Enacting (synced to the store, the manager and Nomad)

    private func isEnacted(_ p: ProposalDoc, store: String?) -> Bool {
        database.enactment(of: p.id, store: store ?? p.storeID) != nil
    }

    /// The manager enacts an approved order or transfer: a signed replenishment event that syncs
    /// to the store's phones and to Nomad.
    private func enact(_ p: ProposalDoc, store: String) {
        guard !store.isEmpty else { enactError = "No store set."; return }
        if let problem = auth.signingProblem { enactError = problem; return }
        do {
            try database.log(ReplenishmentEvent(enact: p, storeID: store, by: auth.username))
            enactError = nil
        } catch { enactError = error.localizedDescription }
    }

    private func enactedLine(_ e: ReplenishmentEvent?) -> String {
        guard let e else { return "" }
        return "Enacted by \(e.by), \(e.at.formatted(date: .abbreviated, time: .shortened)). Synced to the store and to Nomad."
    }

    private var waitingForManager: some View {
        HStack(spacing: 8) {
            Image(systemName: "hourglass").foregroundStyle(CDS.inkSecondary)
            Text("Waiting for the manager to enact. You'll see it here when they do.")
                .font(CDS.body(12, weight: .medium)).foregroundStyle(CDS.inkSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CDS.surfaceSunken, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
    }

    // MARK: - Matching & Counts

    private func computeCounts(_ decisions: [ProposalDoc], store: String?) -> [NomadSeverity: Int] {
        var counts: [NomadSeverity: Int] = [.all: 0, .critical: 0, .warning: 0, .replenishment: 0, .attention: 0, .handled: 0, .operations: 0]

        for p in decisions {
            switch p.kind {
            case .coldChainAlert:
                for a in p.alerts {
                    let key = ColdChainKey(truckID: a.truckID, day: p.day, storeID: store ?? "", alertID: p.id)
                    let status = database.coldChainCase(key).status
                    let sev: NomadSeverity
                    if case .acknowledged = status { sev = .handled }
                    else if a.severity == "critical" { sev = .critical }
                    else { sev = .warning }
                    counts[sev, default: 0] += 1
                    counts[.all, default: 0] += 1
                }
            case .refrigerationAlert:
                for f in p.iotFindings {
                    let key = RefrigKey(storeID: p.storeID, deviceID: f.deviceID, day: p.day, alertID: p.id)
                    let status = database.refrigCase(key).status
                    let sev: NomadSeverity
                    if case .acknowledged = status { sev = .handled }
                    else if f.diagnosis == "real_excursion" { sev = .critical }
                    else { sev = .attention }
                    counts[sev, default: 0] += 1
                    counts[.all, default: 0] += 1
                }
            case .networkAlert:
                for f in p.iotFindings {
                    let isRouter = f.deviceID.localizedCaseInsensitiveContains("router")
                        || f.deviceID.localizedCaseInsensitiveContains("rtr")
                        || f.name.localizedCaseInsensitiveContains("router")
                    let sev: NomadSeverity = (isRouter || f.priority == "high") ? .critical : .warning
                    counts[sev, default: 0] += 1
                    counts[.all, default: 0] += 1
                }
            case .countCheck:
                let sev: NomadSeverity = p.findings.isEmpty ? .operations : .attention
                counts[sev, default: 0] += 1
                counts[.all, default: 0] += 1
            case .purchaseOrder, .replenishment:
                counts[isEnacted(p, store: store) ? .handled : .replenishment, default: 0] += 1
                counts[.all, default: 0] += 1
            case .shiftSummary:
                counts[.operations, default: 0] += 1
                counts[.all, default: 0] += 1
            }
        }
        return counts
    }

    private func matches(severity: NomadSeverity, assignees: [NomadAssignee]) -> Bool {
        let sevMatch: Bool
        if selectedSeverity == .all {
            sevMatch = true
        } else if selectedSeverity == .operations && severity == .replenishment {
            sevMatch = true
        } else {
            sevMatch = (selectedSeverity == severity)
        }
        let assMatch = (selectedAssignee == .all) || assignees.contains(selectedAssignee)
        return sevMatch && assMatch
    }

    // MARK: - Decision Router

    @ViewBuilder
    private func decisionCard(_ p: ProposalDoc, store: String?) -> some View {
        switch p.kind {
        case .refrigerationAlert: refrigeration(p)
        case .coldChainAlert:     coldChain(p, store: store)
        case .networkAlert:       network(p)
        case .countCheck:         countCheck(p)
        case .purchaseOrder:      purchaseOrder(p)
        case .replenishment:      replenishment(p, store: store ?? "")
        case .shiftSummary:       shiftSummary(p)
        }
    }

    // MARK: - Refrigeration Alert (Store Coolers)

    @ViewBuilder
    private func refrigeration(_ p: ProposalDoc) -> some View {
        let filteredFindings = p.iotFindings.filter { f in
            let key = RefrigKey(storeID: p.storeID, deviceID: f.deviceID, day: p.day, alertID: p.id)
            let status = database.refrigCase(key).status
            let sev: NomadSeverity
            if case .acknowledged = status { sev = .handled }
            else if f.diagnosis == "real_excursion" { sev = .critical }
            else { sev = .attention }
            return matches(severity: sev, assignees: [.bob, .manager])
        }

        if !filteredFindings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(p, headline: "\(p.iotFindings.count) cooler alert\(p.iotFindings.count == 1 ? "" : "s")")

                ForEach(filteredFindings, id: \.self) { f in
                    let key = RefrigKey(storeID: p.storeID, deviceID: f.deviceID, day: p.day, alertID: p.id)
                    let caseObj = database.refrigCase(key)
                    let isExcursion = f.diagnosis == "real_excursion"
                    let isAcked: Bool = { if case .acknowledged = caseObj.status { return true }; return false }()
                    let itemID = "refrig-\(p.id)-\(f.deviceID)"
                    let isInvestigating = investigated.contains(itemID) || startExpanded

                    Card(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            // 1. Header with Name, Badge, and Units
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.name.isEmpty ? f.deviceID : f.name)
                                        .font(CDS.body(16, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    if f.unitsAtRisk > 0 {
                                        Text("\(f.deviceID) · \(f.productsAtRisk) products · \(f.unitsAtRisk) units at risk")
                                            .font(CDS.mono(14, weight: .semibold, relativeTo: .caption))
                                            .foregroundStyle(isAcked ? CDS.inkSecondary : CDS.red700)
                                    } else {
                                        Text(f.deviceID).font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                if isAcked {
                                    Badge(text: "Handled · Acknowledged", color: CDS.success, filled: true)
                                } else {
                                    Badge(
                                        text: f.diagnosis.replacingOccurrences(of: "_", with: " ").capitalized,
                                        color: isExcursion ? CDS.red700 : CDS.amber,
                                        filled: isExcursion
                                    )
                                }
                            }

                            // 2. Next Step & Role Assignment
                            roleCallout(
                                roleName: isAcked ? "Manager & Bob" : "Bob (Store Crew) & Manager",
                                roleIcon: isAcked ? "checkmark.circle.fill" : "person.fill",
                                color: isAcked ? CDS.success : (isExcursion ? CDS.red700 : CDS.amberText),
                                action: isAcked
                                    ? "Manager acknowledged excursion. Perishables staged; repair ticket logged."
                                    : "Bob: Log manual probe temperature and move perishables. Manager: Dispatch technician."
                            )

                            // 3. Hero Call to Action
                            if isExcursion {
                                RefrigFollowUpLink(alert: p, deviceID: f.deviceID)
                            }

                            // 4. Collapsible Diagnostic Investigation
                            if !f.evidence.isEmpty || !f.action.isEmpty {
                                investigationToggle(itemID: itemID, isInvestigating: isInvestigating, label: "diagnostic evidence")

                                if isInvestigating {
                                    investigationDetails(action: f.action, evidence: f.evidence, extra: "Device: \(f.deviceID)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cold Chain Alert (In-Transit Trucks)

    @ViewBuilder
    private func coldChain(_ p: ProposalDoc, store: String?) -> some View {
        let filteredAlerts = p.alerts.filter { a in
            let key = ColdChainKey(truckID: a.truckID, day: p.day, storeID: store ?? "", alertID: p.id)
            let status = database.coldChainCase(key).status
            let sev: NomadSeverity
            if case .acknowledged = status { sev = .handled }
            else if a.severity == "critical" { sev = .critical }
            else { sev = .warning }
            return matches(severity: sev, assignees: [.marcus, .manager])
        }

        if !filteredAlerts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                let tolerance = p.toleranceF.map { " · tolerance ±\(Int($0))°F" } ?? ""
                sectionHeader(p, headline: "\(p.alerts.count) truck\(p.alerts.count == 1 ? "" : "s") off set point\(tolerance)")

                ForEach(filteredAlerts, id: \.self) { a in
                    let key = ColdChainKey(truckID: a.truckID, day: p.day, storeID: store ?? "", alertID: p.id)
                    let caseObj = database.coldChainCase(key)
                    let isAcked: Bool = { if case .acknowledged = caseObj.status { return true }; return false }()
                    let isCritical = a.severity == "critical" && !isAcked
                    let itemID = "truck-\(p.id)-\(a.truckID)"
                    let isInvestigating = investigated.contains(itemID) || startExpanded

                    Card(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(a.truckID)
                                        .font(CDS.body(16, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    Text("Temperature drift: \(String(format: "%+.0f°F", a.driftF))")
                                        .font(CDS.mono(14, weight: .semibold, relativeTo: .caption))
                                        .foregroundStyle(isAcked ? CDS.success : (isCritical ? CDS.red700 : CDS.amberText))
                                }
                                Spacer(minLength: 8)
                                if isAcked {
                                    Badge(text: "Handled · Acknowledged", color: CDS.success, filled: true)
                                } else {
                                    Badge(text: a.severity.capitalized, color: isCritical ? CDS.red700 : CDS.amber, filled: isCritical)
                                }
                            }

                            // Role & Next Step Box
                            roleCallout(
                                roleName: isAcked ? "Marcus (Driver)" : "Manager & Marcus (Driver)",
                                roleIcon: isAcked ? "checkmark.circle.fill" : "truck.box.fill",
                                color: isAcked ? CDS.success : (isCritical ? CDS.red700 : CDS.amberText),
                                action: isAcked
                                    ? "Manager acknowledged drift (+5°F). Marcus to inspect seals and unit at store arrival."
                                    : "Manager: Review driver status. Marcus: Inspect reefer unit and reply with cargo temp."
                            )

                            // Hero Call to Action
                            ColdChainFollowUpLink(truckID: a.truckID)

                            // Collapsible Investigation
                            if !a.action.isEmpty || p.toleranceF != nil {
                                investigationToggle(itemID: itemID, isInvestigating: isInvestigating, label: "truck telemetry")

                                if isInvestigating {
                                    investigationDetails(
                                        action: a.action,
                                        evidence: p.toleranceF.map { "Reefer tolerance: ±\(Int($0))°F" } ?? "",
                                        extra: "Fleet ID: \(a.truckID)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Network Alert (Store Hardware Outage)

    @ViewBuilder
    private func network(_ p: ProposalDoc) -> some View {
        let filteredFindings = p.iotFindings.filter { f in
            let isRouter = f.deviceID.localizedCaseInsensitiveContains("router")
                || f.deviceID.localizedCaseInsensitiveContains("rtr")
                || f.name.localizedCaseInsensitiveContains("router")
            let sev: NomadSeverity = (isRouter || f.priority == "high") ? .critical : .warning
            return matches(severity: sev, assignees: [.bob, .manager])
        }

        if !filteredFindings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(p, headline: "\(p.iotFindings.count) store network issue\(p.iotFindings.count == 1 ? "" : "s")")

                ForEach(filteredFindings, id: \.self) { f in
                    let isRouter = f.deviceID.localizedCaseInsensitiveContains("router")
                        || f.deviceID.localizedCaseInsensitiveContains("rtr")
                        || f.name.localizedCaseInsensitiveContains("router")
                    let isCritical = isRouter || f.priority == "high"
                    let itemID = "network-\(p.id)-\(f.deviceID)"
                    let isInvestigating = investigated.contains(itemID) || startExpanded

                    Card(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.name.isEmpty ? f.deviceID : f.name)
                                        .font(CDS.body(16, weight: .bold))
                                        .foregroundStyle(CDS.ink)
                                    if !f.zone.isEmpty {
                                        Text("\(f.deviceID) · \(f.zone)")
                                            .font(CDS.mono(14, relativeTo: .caption))
                                            .foregroundStyle(CDS.inkSecondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                Badge(
                                    text: f.diagnosis.replacingOccurrences(of: "_", with: " ").capitalized,
                                    color: isCritical ? CDS.red700 : CDS.amber,
                                    filled: isCritical
                                )
                            }

                            // Role & Next Step Box
                            roleCallout(
                                roleName: "Bob (Store Crew)",
                                roleIcon: "person.badge.shield.checkmark.fill",
                                color: isCritical ? CDS.red700 : CDS.amberText,
                                action: isRouter
                                    ? "Power cycle router RTR-1 in Office. If link light stays amber, notify Manager."
                                    : "Locate scanner HH-02 in Dairy wall area and place on charging cradle (battery 8%)."
                            )

                            // Quick Action Summary Box if given
                            if !f.action.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "wrench.and.screwdriver.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(CDS.amberText)
                                    Text(f.action)
                                        .font(CDS.body(12, weight: .semibold))
                                        .foregroundStyle(CDS.ink)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(CDS.amberTint, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.amberSoft))
                            }

                            // Collapsible Investigation
                            if !f.impact.isEmpty || !f.evidence.isEmpty {
                                investigationToggle(itemID: itemID, isInvestigating: isInvestigating, label: "outage impact")

                                if isInvestigating {
                                    investigationDetails(action: f.impact, evidence: f.evidence, extra: "Hardware ID: \(f.deviceID)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Operational Plans (PO, Transfers, Count Check, Shift Summary)

    @ViewBuilder
    private func purchaseOrder(_ p: ProposalDoc) -> some View {
        if matches(severity: isEnacted(p, store: p.storeID) ? .handled : .replenishment, assignees: [.bob, .manager]) {
            let units = p.lines.reduce(0) { $0 + $1.orderQuantity }
            let out = p.lines.filter { $0.onHand == 0 }.count
            let isExpanded = expanded.contains(p.id) || startExpanded
            let enacted = database.enactment(of: p.id, store: p.storeID)
            let isEnacted = enacted != nil

            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "shippingbox.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CDS.agent)
                        Eyebrow(text: "SUPPLIER REORDER · \(p.day)")
                        Spacer()
                        Badge(
                            text: isEnacted ? "Enacted & Synced" : "Approved in Nomad",
                            color: isEnacted ? CDS.success : CDS.agent,
                            filled: isEnacted
                        )
                    }

                    Text("\(p.lines.count) lines · \(units.formatted()) units\(out > 0 ? " · \(out) out of stock" : "")")
                        .font(CDS.body(16, weight: .bold))
                        .foregroundStyle(CDS.ink)

                    // Multi-Agent Coordination Tag
                    HStack(spacing: 6) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CDS.agent)
                        Text("Drafted by Nomad from this store's stock · approved by a person")
                            .font(CDS.mono(14, weight: .medium, relativeTo: .caption))
                            .foregroundStyle(CDS.inkSecondary)
                    }

                    // Role Next Step
                    roleCallout(
                        roleName: "Manager & Bob",
                        roleIcon: "cart.fill",
                        color: CDS.agent,
                        action: isEnacted
                            ? "Enacted. Bob: prepare the receiving dock."
                            : "Review approved lines; stage warehouse bay or adjust quantities before enactment."
                    )

                    // Enactment & Multi-Agent Broadcast Action
                    if isEnacted {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(CDS.success)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ENACTED & SYNCED")
                                    .font(CDS.body(11, weight: .bold))
                                    .foregroundStyle(CDS.success)
                                Text(enactedLine(enacted))
                                    .font(CDS.body(12, weight: .medium))
                                    .foregroundStyle(CDS.ink)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(CDS.success.opacity(0.08), in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(CDS.success.opacity(0.25)))
                    } else if !auth.isAdmin {
                        waitingForManager
                    } else {
                        Button {
                            enact(p, store: p.storeID)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text("Enact (syncs to the store and Nomad)")
                                    .font(CDS.body(13, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(CDS.agent, in: Capsule())
                        }
                    }

                    // Call to Action: Inspect Lines
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            toggleExpand(p.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.up.circle.fill" : "list.bullet.circle")
                            Text(isExpanded ? "Hide order lines" : "Review \(p.lines.count) order lines")
                                .font(CDS.body(14, weight: .semibold))
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(PillButtonStyle(prominent: false))

                    if isExpanded {
                        VStack(spacing: 6) {
                            ForEach(p.lines, id: \.self) { l in
                                row(title: l.itemName, detail: "\(l.sku) · on hand \(l.onHand)", trailing: "+\(l.orderQuantity)",
                                    tint: l.onHand == 0 ? CDS.red700 : CDS.ink, note: l.reason)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func replenishment(_ p: ProposalDoc, store: String) -> some View {
        if matches(severity: isEnacted(p, store: store) ? .handled : .replenishment, assignees: [.bob, .manager]) {
            let mine = p.transfers(to: store)
            let units = mine.reduce(0) { $0 + $1.unitsPerStore }
            let isExpanded = expanded.contains(p.id) || startExpanded
            let enacted = database.enactment(of: p.id, store: store)
            let isEnacted = enacted != nil

            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "arrow.left.arrow.right.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CDS.agent)
                        Eyebrow(text: "DC TRANSFER REPLENISHMENT · \(p.day)")
                        Spacer()
                        Badge(
                            text: isEnacted ? "Enacted & Synced" : "Approved in Nomad",
                            color: isEnacted ? CDS.success : CDS.agent,
                            filled: isEnacted
                        )
                    }

                    Text("\(mine.count) SKU\(mine.count == 1 ? "" : "s") coming to \(store) · \(units.formatted()) units")
                        .font(CDS.body(16, weight: .bold))
                        .foregroundStyle(CDS.ink)

                    // Multi-Agent Coordination Tag
                    HStack(spacing: 6) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CDS.agent)
                        Text("Drafted by Nomad from chain stock and the DC reserve · approved by a person")
                            .font(CDS.mono(14, weight: .medium, relativeTo: .caption))
                            .foregroundStyle(CDS.inkSecondary)
                    }

                    // Role Next Step
                    roleCallout(
                        roleName: "Bob (Store Crew)",
                        roleIcon: "shippingbox.fill",
                        color: CDS.agent,
                        action: isEnacted
                            ? "Transfer enacted. Prepare shelf slots for \(mine.count) incoming SKU\(mine.count == 1 ? "" : "s")."
                            : "Prepare shelf slots for \(mine.count) incoming SKU\(mine.count == 1 ? "" : "s") from DC transfer once enacted."
                    )

                    // Enactment & Multi-Agent Broadcast Action
                    if isEnacted {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(CDS.success)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ENACTED & SYNCED")
                                    .font(CDS.body(11, weight: .bold))
                                    .foregroundStyle(CDS.success)
                                Text(enactedLine(enacted))
                                    .font(CDS.body(12, weight: .medium))
                                    .foregroundStyle(CDS.ink)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(CDS.success.opacity(0.08), in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(CDS.success.opacity(0.25)))
                    } else if !auth.isAdmin {
                        waitingForManager
                    } else {
                        Button {
                            enact(p, store: store)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text("Enact (syncs to the store and Nomad)")
                                    .font(CDS.body(13, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(CDS.agent, in: Capsule())
                        }
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            toggleExpand(p.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.up.circle.fill" : "shippingbox")
                            Text(isExpanded ? "Hide transfers" : "Review \(mine.count) transfers")
                                .font(CDS.body(14, weight: .semibold))
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(PillButtonStyle(prominent: false))

                    if isExpanded {
                        VStack(spacing: 6) {
                            ForEach(mine, id: \.self) { t in
                                row(title: t.itemName, detail: "\(t.sku) · \(t.priority) priority", trailing: "+\(t.unitsPerStore)",
                                    tint: t.priority == "high" ? CDS.red700 : CDS.ink, note: t.reason)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func countCheck(_ p: ProposalDoc) -> some View {
        if matches(severity: .attention, assignees: [.bob, .manager]) {
            let recounts = p.findings.filter { $0.action == "recount" }.count
            let restocks = p.findings.count - recounts
            let isExpanded = expanded.contains(p.id) || startExpanded

            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: p.systemImage).font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.ink)
                        Eyebrow(text: "\(p.title) · \(p.day)")
                        Spacer()
                        Badge(text: "Recount Needed", color: CDS.amber, filled: true)
                    }

                    Text("\(recounts) to recount · \(restocks) to restock")
                        .font(CDS.body(15, weight: .semibold))
                        .foregroundStyle(CDS.ink)

                    roleCallout(
                        roleName: "Bob (Store Crew)",
                        roleIcon: "checklist",
                        color: CDS.amber,
                        action: "Conduct physical cycle recount on variance SKUs before end-of-shift."
                    )

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            toggleExpand(p.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.up.circle.fill" : "checklist")
                            Text(isExpanded ? "Hide count findings" : "Inspect \(p.findings.count) count findings")
                                .font(CDS.body(14, weight: .semibold))
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(PillButtonStyle(prominent: false))

                    if isExpanded {
                        VStack(spacing: 6) {
                            ForEach(p.findings, id: \.self) { f in
                                row(title: f.itemName,
                                    detail: "\(f.action == "recount" ? "Recount" : "Restock") · counted \(f.counted), system \(f.systemOnHand)",
                                    trailing: f.action == "recount" ? "\(f.difference > 0 ? "+" : "")\(f.difference)" : "+\(f.orderQuantity)",
                                    tint: f.action == "recount" ? CDS.amber : CDS.ink, note: f.reason)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func shiftSummary(_ p: ProposalDoc) -> some View {
        if matches(severity: .operations, assignees: [.bob, .manager]) {
            let isExpanded = expanded.contains(p.id) || startExpanded

            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: p.systemImage).font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.ink)
                        Eyebrow(text: "\(p.title) · \(p.day)")
                        Spacer()
                        Badge(text: "Approved", color: CDS.success)
                    }

                    Text("End of Shift Summary")
                        .font(CDS.body(15, weight: .semibold))
                        .foregroundStyle(CDS.ink)

                    if !p.highlights.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                toggleExpand(p.id)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isExpanded ? "chevron.up.circle.fill" : "text.alignleft")
                                Text(isExpanded ? "Hide shift highlights" : "View \(p.highlights.count) shift highlights")
                                    .font(CDS.body(14, weight: .semibold))
                                Spacer()
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                        }
                        .buttonStyle(PillButtonStyle(prominent: false))

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(p.highlights, id: \.self) { h in
                                    Label(h, systemImage: "arrow.right.circle")
                                        .font(CDS.body(13, weight: .semibold))
                                        .foregroundStyle(CDS.ink)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Reusable Pieces (Callout, Investigation, Row)

    private func roleCallout(roleName: String, roleIcon: String, color: Color, action: String) -> some View {
        let isMyRole: Bool = {
            if auth.isAdmin && (roleName.lowercased().contains("manager") || roleName.lowercased().contains("marcus")) { return true }
            if !auth.isAdmin && roleName.lowercased().contains("bob") { return true }
            return false
        }()

        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: roleIcon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 16)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("NEXT STEP: \(roleName.uppercased())")
                        .font(CDS.body(11, weight: .bold))
                        .foregroundStyle(color)
                    if isMyRole {
                        Badge(text: "YOUR ROLE", color: color, filled: true)
                    }
                }

                ExpandableProse(text: action, lineLimit: 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(isMyRole ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous)
                .strokeBorder(color.opacity(isMyRole ? 0.6 : 0.25), lineWidth: isMyRole ? 1.5 : 1)
        )
    }

    // MARK: - Manual Crew Floor Reports

    @ViewBuilder
    private func manualReportCard(_ r: ManualFloorReport) -> some View {
        if matches(severity: r.isAcknowledged ? .handled : .attention, assignees: [.bob, .manager]) {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "hand.raised.square.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CDS.amberText)
                        Eyebrow(text: "MANUAL FLOOR REPORT · \(r.location.uppercased())")
                        Spacer()
                        Badge(text: "Manual · Crew Log", color: CDS.amber, filled: true)
                    }

                    Text(r.issue)
                        .font(CDS.body(15, weight: .semibold))
                        .foregroundStyle(CDS.ink)

                    Text("Reported by \(r.author) · \(r.timestamp)")
                        .font(CDS.mono(14, relativeTo: .caption))
                        .foregroundStyle(CDS.inkSecondary)

                    // Role Next Step Callout
                    roleCallout(
                        roleName: r.isAcknowledged ? "Manager & Maintenance" : "Manager & Bob",
                        roleIcon: r.isAcknowledged ? "checkmark.circle.fill" : "briefcase.fill",
                        color: r.isAcknowledged ? CDS.success : CDS.amber,
                        action: r.isAcknowledged
                            ? "Store Manager acknowledged physical report. Work ticket logged with facilities."
                            : "Manager: Review physical observation and acknowledge. Bob: Secure floor hazard."
                    )

                    // Manager Response Action
                    if auth.isAdmin {
                        if r.isAcknowledged {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.seal.fill").foregroundStyle(CDS.success)
                                Text("Acknowledged & Logged by Manager")
                                    .font(CDS.body(12, weight: .semibold))
                                    .foregroundStyle(CDS.success)
                            }
                            .padding(.top, 4)
                        } else {
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                                    if let idx = manualReports.firstIndex(where: { $0.id == r.id }) {
                                        manualReports[idx].isAcknowledged = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.seal.fill")
                                    Text("Acknowledge & Sign Off as Manager")
                                        .font(CDS.body(13, weight: .bold))
                                }
                            }
                            .buttonStyle(PillButtonStyle(prominent: true))
                        }
                    }
                }
            }
        }
    }

    private var reportIssueSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Report Floor Observation")
                    .font(CDS.display(20, weight: .bold))
                Text("Log physical conditions observed by floor crew that sensors or automated rules cannot detect.")
                    .font(CDS.body(13))
                    .foregroundStyle(CDS.inkSecondary)

                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: "Store Location")
                    TextField("e.g. Dairy Wall A-12", text: $newReportLocation)
                        .padding(10)
                        .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(CDS.borderSubtle))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: "Observed Issue")
                    TextField("Describe what you observed...", text: $newReportIssue, axis: .vertical)
                        .lineLimit(3...5)
                        .padding(10)
                        .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius).strokeBorder(CDS.borderSubtle))
                }

                Spacer()

                Button {
                    if !newReportIssue.isEmpty {
                        let report = ManualFloorReport(
                            id: UUID().uuidString,
                            author: "Bob (Store Crew)",
                            location: newReportLocation,
                            issue: newReportIssue,
                            timestamp: "Today · Just now",
                            isAcknowledged: false
                        )
                        manualReports.insert(report, at: 0)
                        newReportIssue = ""
                        showingReportSheet = false
                    }
                } label: {
                    Text("Submit Floor Report to Manager")
                        .font(CDS.body(15, weight: .bold))
                }
                .buttonStyle(PillButtonStyle(prominent: true))
            }
            .padding(16)
            .background(CDS.surfaceSunken)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingReportSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func investigationToggle(itemID: String, isInvestigating: Bool, label: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                toggleInvestigate(itemID)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isInvestigating ? "chevron.down.circle.fill" : "chevron.right.circle")
                    .font(.system(size: 13, weight: .semibold))
                Text(isInvestigating ? "Hide \(label)" : "Investigate \(label)")
                    .font(CDS.body(12, weight: .semibold))
            }
            .foregroundStyle(CDS.info)
            .padding(.vertical, 4)
        }
    }

    private func investigationDetails(action: String, evidence: String, extra: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !action.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Recommended Action")
                    ExpandableProse(text: action, lineLimit: 2)
                }
            }
            if !evidence.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Diagnostic Telemetry")
                    Text(evidence).font(CDS.mono(14, relativeTo: .body)).foregroundStyle(CDS.inkSecondary)
                }
            }
            if !extra.isEmpty {
                Text(extra).font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary.opacity(0.7))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CDS.surfaceSunken, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
    }

    private func sectionHeader(_ p: ProposalDoc, headline: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: p.systemImage).font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.ink)
            Eyebrow(text: "\(p.title) · \(p.day)")
            Spacer()
            Badge(text: "Approved", color: CDS.success)
        }
    }

    private func row(title: String, detail: String, trailing: String, tint: Color, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(CDS.body(14, weight: .semibold)).foregroundStyle(CDS.ink)
                Spacer(minLength: 8)
                Text(trailing).font(CDS.mono(14, weight: .medium)).foregroundStyle(tint)
            }
            Text(detail).font(CDS.mono(11)).foregroundStyle(CDS.inkSecondary)
            if !note.isEmpty { Text(note).font(CDS.body(12)).foregroundStyle(CDS.inkSecondary) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CDS.surfaceSunken, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderSubtle))
    }

    private func toggleExpand(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func toggleInvestigate(_ id: String) {
        if investigated.contains(id) { investigated.remove(id) } else { investigated.insert(id) }
    }
}

/// Capture-screen strip: "Nomad · PO 60 lines · 6 transfers · 1 truck alert". Hidden when there
/// is nothing approved for this store.
struct NomadStrip: View {
    @EnvironmentObject private var database: DatabaseManager
    @Binding var path: NavigationPath

    var body: some View {
        let store = AppConfig.currentStoreID
        let decisions = database.nomadDecisions(store: store)
        if !decisions.isEmpty {
            Button { path.append(Route.nomad) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                    Text("Nomad").font(CDS.body(14, weight: .semibold))
                    Text(Self.digest(decisions, store: store)).font(CDS.mono(12)).foregroundStyle(CDS.inkSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if decisions.contains(where: { $0.kind == .coldChainAlert || $0.kind == .refrigerationAlert }) {
                        Image(systemName: "thermometer.snowflake").font(.system(size: 12, weight: .semibold)).foregroundStyle(CDS.amberText)
                    }
                    if decisions.contains(where: { $0.kind == .networkAlert }) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(CDS.amberText)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(CDS.inkSecondary)
                }
                .foregroundStyle(CDS.ink)
                .padding(.horizontal, 14).frame(height: 40)
                .background(CDS.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(CDS.borderSubtle))
            }
            .accessibilityLabel("Nomad decisions: \(Self.digest(decisions, store: store))")
            .padding(.horizontal, 16).padding(.bottom, 4)
        }
    }

    static func digest(_ decisions: [ProposalDoc], store: String?) -> String {
        decisions.map { p -> String in
            switch p.kind {
            case .purchaseOrder: return "PO \(p.lines.count) lines"
            case .replenishment: return "\(store.map { p.transfers(to: $0).count } ?? 0) transfers"
            case .countCheck: return "\(p.findings.count) to check"
            case .shiftSummary: return "shift summary"
            case .coldChainAlert: return "\(p.alerts.count) truck alert\(p.alerts.count == 1 ? "" : "s")"
            case .refrigerationAlert: return "chiller alert"
            case .networkAlert: return "network alert"
            }
        }
        .joined(separator: " · ")
    }
}
