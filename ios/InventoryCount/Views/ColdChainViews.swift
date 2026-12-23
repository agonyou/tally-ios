//  ColdChainViews.swift
//  The cold-chain follow-up. One case per store, truck and alert day, built from the events in
//  inventory.coldchain:
//  - the store crew asks the driver for the reefer temperature, sends the case to the manager,
//    and can share a written summary (Messages or Mail); each is logged with a time;
//  - the truck's driver (crew "truck-<id>") answers with a reading;
//  - the manager acknowledges.
//  The food-safety clock runs from Nomad's alert (ColdChainClock).

import SwiftUI
import UIKit

// MARK: - One case

struct ColdChainCaseView: View {
    let key: ColdChainKey
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState
    @State private var note = ""
    @State private var reading = ""
    @State private var message: String?
    @State private var sharing: String?
    @FocusState private var focused: Bool

    private enum Role { case crew, driver, manager, viewer }
    private var role: Role {
        if auth.isAdmin { return .manager }
        if AppConfig.currentTruckID == key.truckID || auth.currentRole == .driver { return .driver }
        if AppConfig.currentStoreID == key.storeID { return .crew }
        return .viewer
    }

    var body: some View {
        let c = database.coldChainCase(key)
        let truck = database.trucks.first { $0.truckID == key.truckID }
        let alert = database.coldChainAlert.flatMap { $0.id == key.alertID || key.alertID.isEmpty ? $0 : nil }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Cold-chain follow-up", subtitle: "\(key.truckID) · \(key.storeID) · \(key.day)")
                    truckCard(truck, alert: alert)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        statusLine(c.status, alert: alert, now: context.date)
                    }
                    Eyebrow(text: "On record · \(c.events.count)")
                    if c.events.isEmpty {
                        Text("Nothing logged yet.").font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                    ForEach(c.events) { eventRow($0) }
                    actions(c, truck: truck)
                        .id("truckActions")
                    if let message { Text(message).font(CDS.body(13)).foregroundStyle(CDS.red700) }
                }
                .padding(16)
            }
            .background(CDS.surfaceSunken.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                ColdChainNotifier.shared.requestPermissionIfNeeded()
                #if DEBUG
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-tallyScrollToButtons") {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        proxy.scrollTo("truckActions", anchor: .bottom)
                    }
                }
                #endif
            }
            .sheet(item: Binding(get: { sharing.map(ShareText.init) }, set: { sharing = $0?.text })) { item in
                ActivitySheet(text: item.text) { channel in log(.share, channel: channel) }
            }
        }
    }

    // MARK: Pieces

    private func truckCard(_ truck: Truck?, alert: ProposalDoc?) -> some View {
        Card(padding: 12, tint: CDS.amberTint, border: CDS.amberSoft) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "thermometer.snowflake").foregroundStyle(CDS.amberText)
                    Text(key.truckID).font(CDS.mono(14, weight: .semibold)).foregroundStyle(CDS.ink)
                    Spacer()
                    if let a = alert?.alerts.first(where: { $0.truckID == key.truckID }) {
                        Badge(text: "Nomad · \(a.severity)", color: a.severity == "critical" ? CDS.red700 : CDS.amber)
                    }
                }
                if let truck {
                    Text(truck.name).font(CDS.body(12)).foregroundStyle(CDS.inkSecondary)
                    if let temp = truck.reeferTempF, let set = truck.setPointF {
                        Text("Telematics: reefer \(Int(temp)) °F, set \(Int(set)) °F" +
                             (truck.lastPing.map { " · last ping \($0.formatted(.relative(presentation: .named)))" } ?? ""))
                            .font(CDS.body(12, weight: .semibold)).foregroundStyle(CDS.ink)
                    }
                    if !truck.driverName.isEmpty {
                        Text("Driver \(truck.driverName)").font(CDS.body(12)).foregroundStyle(CDS.inkSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func statusLine(_ status: ColdChainCase.Status, alert: ProposalDoc?, now: Date) -> some View {
        let clock = alert.map { ColdChainClock.elapsedText(since: ColdChainClock.start(for: $0), now: now) }
        let (text, color): (String, Color) = {
            switch status {
            case .notContacted: return ("Driver not contacted yet", CDS.amber)
            case .waitingOnDriver(let since):
                return ("Waiting on driver since \(since.formatted(date: .omitted, time: .shortened)) · \(ColdChainClock.minutes(since: since, now: now)) min", CDS.amber)
            case .driverReplied(let temp, let at):
                return ("Driver reported \(ColdChainEvent.degrees(temp)) °F at \(at.formatted(date: .omitted, time: .shortened))", CDS.info)
            case .sentToManager(let at): return ("Sent to manager at \(at.formatted(date: .omitted, time: .shortened)) · not yet acknowledged", CDS.info)
            case .acknowledged(let by, let at): return ("Acknowledged by \(by) at \(at.formatted(date: .omitted, time: .shortened))", CDS.success)
            }
        }()
        VStack(alignment: .leading, spacing: 4) {
            Badge(text: text, color: color)
            if let clock { Text(clock).font(CDS.mono(14, weight: .medium, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary) }
        }
    }

    private func eventRow(_ e: ColdChainEvent) -> some View {
        let (icon, text): (String, String) = {
            switch e.kind {
            case .request: return ("paperplane", "Asked the driver to confirm the reefer temperature")
            case .reply: return ("thermometer.medium", "Reported reefer \(e.reeferTempF.map(ColdChainEvent.degrees) ?? "?") °F")
            case .escalate: return ("arrow.up.forward.circle", "Sent to the manager")
            case .share: return ("square.and.arrow.up", "Shared a summary" + (e.channel.map { $0 == "other" ? "" : " by \($0 == "mail" ? "Mail" : "Messages")" } ?? ""))
            case .ack: return ("checkmark.seal", "Acknowledged")
            }
        }()
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.ink).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(CDS.body(16, weight: .semibold)).foregroundStyle(CDS.ink)
                Text("\(e.by) · \(e.at.formatted(date: .abbreviated, time: .shortened))").font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                if !e.note.isEmpty { Text(e.note).font(CDS.body(14)).foregroundStyle(CDS.inkSecondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderSubtle))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actions(_ c: ColdChainCase, truck: Truck?) -> some View {
        if auth.username.isEmpty {
            Text("Sign in to cloud sync (Model & sync) to log follow-up, so your manager sees it.")
                .font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
        } else {
            switch role {
            case .crew:
                VStack(alignment: .leading, spacing: 10) {
                    noteField("Note (optional)")
                    Button { log(.request) } label: { Label("Ask driver for the temperature", systemImage: "paperplane") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                    Button { log(.escalate) } label: { Label("Send to manager", systemImage: "arrow.up.forward.circle") }
                        .buttonStyle(PillButtonStyle())
                    Button { sharing = summary(c, truck: truck) } label: { Label("Share a summary", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PillButtonStyle())
                }
            case .driver:
                VStack(alignment: .leading, spacing: 10) {
                    Eyebrow(text: "Your reading")
                    TextField("Reefer temperature °F", text: $reading)
                        .keyboardType(.numbersAndPunctuation).focused($focused)
                        .font(CDS.mono(18, weight: .semibold))
                        .padding(12).background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                    noteField("Note (optional), e.g. door seal checked")
                    Button { sendReading() } label: { Label("Send reading", systemImage: "thermometer.medium") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            case .manager:
                if c.status.isOpen && !c.events.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        noteField("Note (optional)")
                        Button { log(.ack) } label: { Label("Acknowledge", systemImage: "checkmark.seal") }
                            .buttonStyle(PillButtonStyle(prominent: true))
                    }
                }
            case .viewer:
                EmptyView()
            }
        }
    }

    private func noteField(_ prompt: String) -> some View {
        TextField(prompt, text: $note, axis: .vertical)
            .lineLimit(1...4).focused($focused)
            .font(CDS.body(14))
            .padding(12).background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
    }

    // MARK: Logging

    private func sendReading() {
        guard let temp = Double(reading.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)),
              (-40...120).contains(temp) else {
            message = "Enter the reefer temperature in °F, like 38."; return
        }
        log(.reply, reading: temp)
    }

    private func log(_ kind: ColdChainEvent.Kind, reading: Double? = nil, channel: String? = nil) {
        let text = kind == .share ? "" : note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try database.log(ColdChainEvent(kind: kind, key: key, by: auth.username, note: text,
                                            reeferTempF: reading, channel: channel))
            message = nil
            if kind != .share { note = ""; self.reading = "" }
            focused = false
        } catch { message = error.localizedDescription }
    }

    private func summary(_ c: ColdChainCase, truck: Truck?) -> String {
        var lines = ["Cold-chain follow-up · \(key.truckID) · \(key.storeID) · \(key.day)"]
        if let truck, let temp = truck.reeferTempF, let set = truck.setPointF {
            lines.append("Telematics: reefer \(Int(temp)) °F, set point \(Int(set)) °F")
        }
        if let alert = database.coldChainAlert {
            lines.append(ColdChainClock.elapsedText(since: ColdChainClock.start(for: alert)))
        }
        for e in c.events {
            let time = e.at.formatted(date: .omitted, time: .shortened)
            switch e.kind {
            case .request: lines.append("\(time) \(e.by) asked the driver for the reefer temperature")
            case .reply: lines.append("\(time) driver \(e.by) reported \(e.reeferTempF.map(ColdChainEvent.degrees) ?? "?") °F")
            case .escalate: lines.append("\(time) \(e.by) sent it to the manager")
            case .share: lines.append("\(time) \(e.by) shared a summary")
            case .ack: lines.append("\(time) \(e.by) acknowledged")
            }
            if !e.note.isEmpty { lines.append("   \(e.note)") }
        }
        if case .waitingOnDriver(let since) = c.status {
            lines.append("No reply from the driver yet (asked \(since.formatted(date: .omitted, time: .shortened))).")
        }
        return lines.joined(separator: "\n")
    }
}

private struct ShareText: Identifiable { let text: String; var id: String { text } }

/// The share sheet, reporting where the summary went (messages, mail or other) once it was sent.
private struct ActivitySheet: UIViewControllerRepresentable {
    let text: String
    let onShared: (String) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        vc.completionWithItemsHandler = { type, completed, _, _ in
            guard completed else { return }
            onShared(type == .message ? "messages" : type == .mail ? "mail" : "other")
        }
        return vc
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - The cases for this phone

struct ColdChainInboxView: View {
    /// Set when this is the driver's home screen: shows the way to Model & sync (sign in, crew).
    var settingsPath: Binding<NavigationPath>? = nil
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState

    var body: some View {
        let cases = ColdChainInbox.cases(database.coldChainCases, isAdmin: auth.isAdmin)
        let storeCases = RefrigInbox.cases(database: database, isAdmin: auth.isAdmin)
        let driverTruckID = settingsPath != nil
            ? DeliveriesView.driverTruckID(currentTruckID: AppConfig.currentTruckID,
                                           role: auth.currentRole,
                                           username: auth.username,
                                           trucks: database.trucks)
            : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    ScreenHeader(title: "Cold-chain follow-up", subtitle: ColdChainInbox.subtitle(isAdmin: auth.isAdmin))
                    Spacer()
                    if let settingsPath {
                        SyncStatePill(path: settingsPath)
                    }
                    RoleAvatarMenu(path: settingsPath)
                }
                if let truckID = driverTruckID {
                    driverCargoCard(truckID: truckID)
                }
                if cases.isEmpty && storeCases.isEmpty {
                    ContentUnavailableCompat(title: "Nothing to follow up", systemImage: "thermometer.snowflake",
                                             message: "Requests and cases appear here as they are logged.")
                }
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 10) { ForEach(cases) { caseRow($0, now: context.date) } }
                }
                if !storeCases.isEmpty {
                    Eyebrow(text: "Store cases").padding(.top, 6)
                    VStack(spacing: 10) { ForEach(storeCases) { storeCaseRow($0) } }
                }
            }
            .padding(16)
        }
        .background(CDS.surfaceSunken.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private func driverCargoCard(truckID: String) -> some View {
        let truck = database.trucks.first { $0.truckID == truckID }
        let cargo = DeliveriesView.driverShipments(for: truckID, truck: truck, shipments: database.shipments)
        let totalUnits = cargo.reduce(0) { $0 + $1.totalUnits }
        let tolerance = database.proposals.first { $0.kind == .coldChainAlert }?.toleranceF ?? 3
        let outOfRange = truck?.driftF.map { abs($0) > tolerance } ?? false
        let reeferLine: String = {
            guard let t = truck, let temp = t.reeferTempF, let set = t.setPointF, let d = t.driftF else {
                return "Truck \(truckID) · tap to view cargo & telemetry"
            }
            let state = abs(d) > tolerance ? String(format: "%+.0f °F off", d) : "in range"
            return String(format: "Reefer %.0f °F, set %.0f °F (%@)", temp, set, state)
        }()
        let cargoLine: String = cargo.isEmpty
            ? "View truck status & assigned cargo"
            : "\(cargo.count) shipment\(cargo.count == 1 ? "" : "s") (\(cargo.map(\.shipmentID).joined(separator: ", "))) · \(totalUnits.formatted()) units"
        return NavigationLink(value: Route.deliveries) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "truck.box.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(outOfRange ? CDS.amberText : CDS.info)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Truck & cargo · \(truckID)")
                            .font(CDS.mono(13, weight: .semibold))
                            .foregroundStyle(CDS.ink)
                        if outOfRange {
                            Badge(text: "Warm", color: CDS.amber)
                        }
                    }
                    Text(reeferLine)
                        .font(CDS.body(12, weight: .semibold))
                        .foregroundStyle(outOfRange ? CDS.amberText : CDS.success)
                    Text(cargoLine)
                        .font(CDS.mono(11))
                        .foregroundStyle(CDS.inkSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CDS.inkSecondary)
            }
            .padding(12)
            .background(outOfRange ? CDS.amberTint : CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(outOfRange ? CDS.amberSoft : CDS.borderSubtle))
        }
        .buttonStyle(.plain)
    }

    private func storeCaseRow(_ c: RefrigCase) -> some View {
        let name = database.refrigerationAlert(store: c.storeID, id: c.key.alertID.isEmpty ? nil : c.key.alertID)?
            .iotFindings.first { $0.deviceID == c.deviceID }?.name ?? ""
        return NavigationLink(value: Route.refrigCase(c.key)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "snowflake").foregroundStyle(c.status.isOpen ? CDS.amberText : CDS.success)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(c.deviceID) · \(c.storeID)" + (name.isEmpty ? "" : " · \(name)"))
                        .font(CDS.mono(13, weight: .semibold)).foregroundStyle(CDS.ink)
                    Text(c.statusText().prefix(1).uppercased() + c.statusText().dropFirst()).font(CDS.body(12)).foregroundStyle(CDS.inkSecondary)
                    Text(c.events.isEmpty ? "Nothing on record yet"
                                          : "\(c.events.count) on record · last \(c.events.last?.at.formatted(date: .omitted, time: .shortened) ?? "")")
                        .font(CDS.mono(11)).foregroundStyle(CDS.inkSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(CDS.inkSecondary)
            }
            .padding(12)
            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderSubtle))
        }
        .buttonStyle(.plain)
    }

    private func caseRow(_ c: ColdChainCase, now: Date) -> some View {
        NavigationLink(value: Route.coldChain(c.key)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "thermometer.snowflake").foregroundStyle(c.status.isOpen ? CDS.amberText : CDS.success)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(c.truckID) · \(c.storeID)").font(CDS.mono(13, weight: .semibold)).foregroundStyle(CDS.ink)
                    Text(ColdChainInbox.statusText(c.status, now: now)).font(CDS.body(12)).foregroundStyle(CDS.inkSecondary)
                    Text("\(c.events.count) on record · last \(c.events.last?.at.formatted(date: .omitted, time: .shortened) ?? "")")
                        .font(CDS.mono(11)).foregroundStyle(CDS.inkSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(CDS.inkSecondary)
            }
            .padding(12)
            .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderSubtle))
        }
        .buttonStyle(.plain)
    }
}

/// Which cases each kind of user follows: the driver their truck's, the manager every one, the
/// store crew their store's.
enum ColdChainInbox {
    static func cases(_ all: [ColdChainCase], isAdmin: Bool) -> [ColdChainCase] {
        if isAdmin { return all }
        if let truck = AppConfig.currentTruckID { return all.filter { $0.truckID == truck } }
        if let store = AppConfig.currentStoreID { return all.filter { $0.storeID == store } }
        return []
    }

    static func subtitle(isAdmin: Bool) -> String {
        if isAdmin { return "Every store's cases" }
        if let truck = AppConfig.currentTruckID { return "Requests for \(truck)" }
        return AppConfig.currentStoreID.map { "Cases at \($0)" } ?? ""
    }

    static func statusText(_ s: ColdChainCase.Status, now: Date) -> String {
        switch s {
        case .notContacted: return "Driver not contacted yet"
        case .waitingOnDriver(let since): return "Waiting on driver · \(ColdChainClock.minutes(since: since, now: now)) min"
        case .driverReplied(let temp, _): return "Driver reported \(ColdChainEvent.degrees(temp)) °F"
        case .sentToManager(let at): return "With the manager since \(at.formatted(date: .omitted, time: .shortened))"
        case .acknowledged(let by, _): return "Acknowledged by \(by)"
        }
    }

    /// What the main-screen strip says, or nil to hide it: open requests for a driver, cases
    /// waiting for a manager, open cases for a store crew.
    static func strip(_ all: [ColdChainCase], isAdmin: Bool) -> String? {
        let mine = cases(all, isAdmin: isAdmin)
        if isAdmin {
            let n = mine.filter { if case .sentToManager = $0.status { return true }; return false }.count
            return n == 0 ? nil : "\(n) to acknowledge"
        }
        if AppConfig.currentTruckID != nil {
            let n = mine.filter { if case .waitingOnDriver = $0.status { return true }; return false }.count
            return n == 0 ? nil : "\(n) request\(n == 1 ? "" : "s") for your reading"
        }
        let open = mine.filter { $0.status.isOpen && !$0.events.isEmpty }
        return open.isEmpty ? nil : open.map { "\($0.truckID) \(statusText($0.status, now: Date()).lowercased())" }.joined(separator: " · ")
    }
}

/// Main-screen strip for the cold-chain follow-up, like the Nomad strip. Hidden when there is
/// nothing open for this phone.
struct ColdChainStrip: View {
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState
    @Binding var path: NavigationPath

    var body: some View {
        let parts = [ColdChainInbox.strip(database.coldChainCases, isAdmin: auth.isAdmin),
                     RefrigInbox.strip(database: database, isAdmin: auth.isAdmin)].compactMap { $0 }
        if !parts.isEmpty {
            let text = parts.joined(separator: " · ")
            Button { path.append(Route.coldChainInbox) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "thermometer.snowflake").font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.amberText)
                    Text("Cold chain").font(CDS.body(14, weight: .semibold))
                    Text(text).font(CDS.mono(12)).foregroundStyle(CDS.inkSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(CDS.inkSecondary)
                }
                .foregroundStyle(CDS.ink)
                .padding(.horizontal, 14).frame(height: 40)
                .background(CDS.amberTint, in: Capsule())
                .overlay(Capsule().strokeBorder(CDS.amberSoft))
            }
            .accessibilityLabel("Cold chain: \(text)")
            .padding(.horizontal, 16).padding(.bottom, 4)
        }
    }
}

/// "Follow up with the driver" under a truck the cold-chain alert names (store crew),
/// or "Reply with reefer reading" when an open case exists on the driver's truck.
struct ColdChainFollowUpLink: View {
    let truckID: String
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState

    var body: some View {
        if let store = AppConfig.currentStoreID, let alert = database.coldChainAlert,
           alert.alerts.contains(where: { $0.truckID == truckID }) {
            let key = ColdChainKey(truckID: truckID, day: alert.day, storeID: store, alertID: alert.id)
            let status = database.coldChainCase(key).status
            NavigationLink(value: Route.coldChain(key)) {
                Label(status == .notContacted ? "Follow up with the driver"
                                              : "Follow-up: \(ColdChainInbox.statusText(status, now: Date()).lowercased())",
                      systemImage: "paperplane")
                    .font(CDS.body(13, weight: .semibold))
            }
            .buttonStyle(PillButtonStyle(prominent: status == .notContacted))
        } else if AppConfig.currentTruckID == truckID || auth.currentRole == .driver,
                  let activeCase = database.coldChainCases.first(where: { $0.truckID == truckID && $0.status.isOpen })
                    ?? database.coldChainCases.first(where: { $0.truckID == truckID }) {
            let waiting: Bool = { if case .waitingOnDriver = activeCase.status { return true }; return false }()
            NavigationLink(value: Route.coldChain(activeCase.key)) {
                Label(waiting ? "Reply with reefer reading"
                              : "Follow-up: \(ColdChainInbox.statusText(activeCase.status, now: Date()).lowercased())",
                      systemImage: waiting ? "thermometer.medium" : "paperplane")
                    .font(CDS.body(13, weight: .semibold))
            }
            .buttonStyle(PillButtonStyle(prominent: waiting))
        }
    }
}

// MARK: - Store case follow-up (a refrigeration alert's real excursion)

/// The follow-up on one failing case in the store: the crew takes the product temperature,
/// moves the product, calls service and sends it to the manager, who acknowledges. Every step is
/// on the record with who and when. The food-safety clock runs from Nomad's alert.
struct RefrigCaseView: View {
    let key: RefrigKey
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var auth: AuthState
    @State private var note = ""
    @State private var reading = ""
    @State private var message: String?
    @State private var sharing: String?
    @FocusState private var focused: Bool

    private var alert: ProposalDoc? { database.refrigerationAlert(store: key.storeID, id: key.alertID.isEmpty ? nil : key.alertID) }
    private var finding: ProposalDoc.StoreIoTFinding? { alert?.iotFindings.first { $0.deviceID == key.deviceID } }
    private var name: String { finding.map { $0.name.isEmpty ? key.deviceID : $0.name } ?? key.deviceID }
    private var isCrew: Bool { !auth.isAdmin && AppConfig.currentStoreID == key.storeID }

    var body: some View {
        let c = database.refrigCase(key)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Case follow-up", subtitle: "\(key.deviceID) · \(key.storeID) · \(key.day)")
                    caseCard
                    TimelineView(.periodic(from: .now, by: 30)) { context in statusLine(c, now: context.date) }
                    checklist(c)
                    Eyebrow(text: "On record · \(c.events.count)")
                    if c.events.isEmpty {
                        Text("Nothing logged yet.").font(CDS.body(13)).foregroundStyle(CDS.inkSecondary)
                    }
                    ForEach(c.events) { eventRow($0) }
                    actions(c)
                        .id("caseActions")
                    if let message { Text(message).font(CDS.body(13)).foregroundStyle(CDS.red700) }
                }
                .padding(16)
            }
            .background(CDS.surfaceSunken.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                ColdChainNotifier.shared.requestPermissionIfNeeded()
                #if DEBUG
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-tallyScrollToButtons") {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        proxy.scrollTo("caseActions", anchor: .bottom)
                    }
                }
                #endif
            }
            .sheet(item: Binding(get: { sharing.map(ShareText.init) }, set: { sharing = $0?.text })) { item in
                ActivitySheet(text: item.text) { channel in log(.share, channel: channel) }
            }
        }
    }

    // MARK: Pieces

    private var caseCard: some View {
        Card(padding: 12, tint: CDS.amberTint, border: CDS.amberSoft) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "snowflake").foregroundStyle(CDS.amberText)
                    Text(name).font(CDS.body(16, weight: .bold)).foregroundStyle(CDS.ink)
                    Spacer()
                    Badge(text: "Nomad · real excursion", color: CDS.red700)
                }
                if let f = finding {
                    if f.unitsAtRisk > 0 {
                        Text("\(f.productsAtRisk) products · \(f.unitsAtRisk.formatted()) units at risk")
                            .font(CDS.body(14, weight: .semibold)).foregroundStyle(CDS.red700)
                    }
                    if !f.evidence.isEmpty {
                        ExpandableProse(text: f.evidence, lineLimit: 2)
                    }
                    if !f.action.isEmpty {
                        ExpandableProse(text: "Nomad: \(f.action)", lineLimit: 2)
                    }
                }
            }
        }
    }

    private func statusLine(_ c: RefrigCase, now: Date) -> some View {
        let clock = alert.map { ColdChainClock.elapsedText(since: ColdChainClock.start(for: $0), now: now) }
        let color: Color = {
            switch c.status {
            case .notStarted: return CDS.amber
            case .inProgress, .sentToManager: return CDS.info
            case .acknowledged: return CDS.success
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Badge(text: c.statusText(now: now).prefix(1).uppercased() + c.statusText(now: now).dropFirst(), color: color)
            if let clock { Text(clock).font(CDS.mono(14, weight: .medium, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary) }
        }
    }

    private func checklist(_ c: RefrigCase) -> some View {
        let reading = c.latestReading?.productTempF.map { "Product temperature taken: \(ColdChainEvent.degrees($0)) °F" }
        let items: [(Bool, String)] = [
            (reading != nil, reading ?? "Take the product temperature"),
            (c.productMoved, c.productMoved ? "Product moved" : "Move the product"),
            (c.serviceCalled, c.serviceCalled ? "Service called" : "Call refrigeration service"),
            (c.status != .notStarted && c.status != .inProgress, "Sent to the manager"),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.1) { done, text in
                Label(text, systemImage: done ? "checkmark.circle.fill" : "circle")
                    .font(CDS.body(15, weight: done ? .semibold : .regular))
                    .foregroundStyle(done ? CDS.success : CDS.ink)
            }
        }
    }

    private func eventRow(_ e: RefrigEvent) -> some View {
        let (icon, text): (String, String) = {
            switch e.kind {
            case .reading: return ("thermometer.medium", "Product temperature \(e.productTempF.map(ColdChainEvent.degrees) ?? "?") °F")
            case .moved: return ("shippingbox", "Moved the product")
            case .service: return ("wrench.and.screwdriver", "Called refrigeration service")
            case .escalate: return ("arrow.up.forward.circle", "Sent to the manager")
            case .share: return ("square.and.arrow.up", "Shared a summary" + (e.channel.map { $0 == "other" ? "" : " by \($0 == "mail" ? "Mail" : "Messages")" } ?? ""))
            case .ack: return ("checkmark.seal", "Acknowledged")
            }
        }()
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(CDS.ink).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(CDS.body(16, weight: .semibold)).foregroundStyle(CDS.ink)
                Text("\(e.by) · \(e.at.formatted(date: .abbreviated, time: .shortened))").font(CDS.mono(14, relativeTo: .caption)).foregroundStyle(CDS.inkSecondary)
                if !e.note.isEmpty { Text(e.note).font(CDS.body(14)).foregroundStyle(CDS.inkSecondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CDS.rowRadius, style: .continuous).strokeBorder(CDS.borderSubtle))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actions(_ c: RefrigCase) -> some View {
        if auth.username.isEmpty {
            Text("Sign in to cloud sync (Model & sync) to log follow-up, so your manager sees it.")
                .font(CDS.body(14)).foregroundStyle(CDS.inkSecondary)
        } else if auth.isAdmin {
            if c.status.isOpen && !c.events.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    noteField("Note (optional)")
                    Button { log(.ack) } label: { Label("Acknowledge", systemImage: "checkmark.seal") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            }
        } else if isCrew && c.status.isOpen {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Product temperature (hand thermometer)")
                HStack(spacing: 8) {
                    TextField("°F", text: $reading)
                        .keyboardType(.numbersAndPunctuation).focused($focused)
                        .font(CDS.mono(20, weight: .bold))
                        .padding(12).background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
                    Button { sendReading() } label: { Label("Log", systemImage: "thermometer.medium") }
                        .buttonStyle(PillButtonStyle(prominent: c.latestReading == nil))
                }
                noteField("Note (optional), e.g. moved to the walk-in, ticket number")
                Button { log(.moved) } label: { Label("Product moved", systemImage: "shippingbox") }
                    .buttonStyle(PillButtonStyle(prominent: c.latestReading != nil && !c.productMoved))
                Button { log(.service) } label: { Label("Service called", systemImage: "wrench.and.screwdriver") }
                    .buttonStyle(PillButtonStyle(prominent: c.productMoved && !c.serviceCalled))
                Button { log(.escalate) } label: { Label("Send to manager", systemImage: "arrow.up.forward.circle") }
                    .buttonStyle(PillButtonStyle(prominent: c.productMoved && c.serviceCalled))
                Button { sharing = summary(c) } label: { Label("Share a summary", systemImage: "square.and.arrow.up") }
                    .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func noteField(_ prompt: String) -> some View {
        TextField(prompt, text: $note, axis: .vertical)
            .lineLimit(1...4).focused($focused)
            .font(CDS.body(15))
            .padding(12).background(CDS.surface, in: RoundedRectangle(cornerRadius: CDS.rowRadius))
    }

    // MARK: Logging

    private func sendReading() {
        guard let temp = Double(reading.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)),
              (-40...120).contains(temp) else {
            message = "Enter the product temperature in °F, like 43."; return
        }
        log(.reading, reading: temp)
    }

    private func log(_ kind: RefrigEvent.Kind, reading: Double? = nil, channel: String? = nil) {
        let text = kind == .share || kind == .reading ? "" : note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try database.log(RefrigEvent(kind: kind, key: key, by: auth.username, note: text,
                                         productTempF: reading, channel: channel))
            message = nil
            if kind == .reading { self.reading = "" } else if kind != .share { note = "" }
            focused = false
        } catch { message = error.localizedDescription }
    }

    private func summary(_ c: RefrigCase) -> String {
        var lines = ["Case follow-up · \(name) (\(key.deviceID)) · \(key.storeID) · \(key.day)"]
        if let f = finding {
            lines.append("Nomad: real excursion, \(f.productsAtRisk) products / \(f.unitsAtRisk) units at risk")
            if !f.evidence.isEmpty { lines.append(f.evidence) }
        }
        if let alert { lines.append(ColdChainClock.elapsedText(since: ColdChainClock.start(for: alert))) }
        for e in c.events {
            let time = e.at.formatted(date: .omitted, time: .shortened)
            switch e.kind {
            case .reading: lines.append("\(time) \(e.by) took the product temperature: \(e.productTempF.map(ColdChainEvent.degrees) ?? "?") °F")
            case .moved: lines.append("\(time) \(e.by) moved the product")
            case .service: lines.append("\(time) \(e.by) called refrigeration service")
            case .escalate: lines.append("\(time) \(e.by) sent it to the manager")
            case .share: lines.append("\(time) \(e.by) shared a summary")
            case .ack: lines.append("\(time) \(e.by) acknowledged")
            }
            if !e.note.isEmpty { lines.append("   \(e.note)") }
        }
        let left = c.toDo
        if !left.isEmpty { lines.append("Still to do: " + left.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }
}

/// "Follow up" under a real excursion on the Nomad screen, for that store's crew and the manager.
struct RefrigFollowUpLink: View {
    let alert: ProposalDoc
    let deviceID: String
    @EnvironmentObject private var database: DatabaseManager

    var body: some View {
        let key = RefrigKey(storeID: alert.storeID, deviceID: deviceID, day: alert.day, alertID: alert.id)
        let c = database.refrigCase(key)
        NavigationLink(value: Route.refrigCase(key)) {
            Label(c.status == .notStarted ? "Follow up on this case" : "Follow-up: \(c.statusText())",
                  systemImage: "checklist")
                .font(CDS.body(13, weight: .semibold))
        }
        .buttonStyle(PillButtonStyle(prominent: c.status == .notStarted))
    }
}

/// Which store cases each kind of user follows: the manager every one, a store crew their store's
/// (including ones not started yet, from today's alert), a driver none.
@MainActor
enum RefrigInbox {
    static func cases(database: DatabaseManager, isAdmin: Bool) -> [RefrigCase] {
        if AppConfig.currentTruckID != nil { return [] }
        if isAdmin { return database.refrigCases }
        guard let store = AppConfig.currentStoreID else { return [] }
        var mine = database.refrigCases.filter { $0.storeID == store }
        if let alert = database.refrigerationAlert(store: store) {
            for f in alert.iotFindings where f.diagnosis == "real_excursion" {
                let key = RefrigKey(storeID: store, deviceID: f.deviceID, day: alert.day, alertID: alert.id)
                if !mine.contains(where: { $0.caseID == key.caseID }) { mine.insert(database.refrigCase(key), at: 0) }
            }
        }
        return mine
    }

    static func strip(database: DatabaseManager, isAdmin: Bool) -> String? {
        let mine = cases(database: database, isAdmin: isAdmin)
        if isAdmin {
            let n = mine.filter { if case .sentToManager = $0.status { return true }; return false }.count
            return n == 0 ? nil : "\(n) case\(n == 1 ? "" : "s") to acknowledge"
        }
        let open = mine.filter(\.status.isOpen)
        return open.isEmpty ? nil : open.map { "\($0.deviceID) \($0.statusText())" }.joined(separator: " · ")
    }
}
