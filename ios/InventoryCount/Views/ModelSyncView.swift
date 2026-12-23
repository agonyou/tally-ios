//  ModelSyncView.swift
//  On-device model card, capture options, peer-to-peer sync + nearby peers,
//  optional Capella cloud sync (sign in).

import SwiftUI

struct ModelSyncView: View {
    @EnvironmentObject private var database: DatabaseManager
    @EnvironmentObject private var model: InventoryModel
    @EnvironmentObject private var settings: CaptureSettings
    @EnvironmentObject private var multipeer: MultipeerSyncManager
    @EnvironmentObject private var replication: ReplicationManager
    @EnvironmentObject private var authState: AuthState

    @State private var cloudUser = ""
    @State private var cloudPass = ""
    @State private var cloudError: String?
    @State private var showingLogs = false
    @State private var hasLogs = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader(title: "Model & sync")
                modelCard
                captureOptions
                peerCard
                cloudCard

                if hasLogs {
                    Button { showingLogs = true } label: {
                        Label("Share sync logs", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(PillButtonStyle())
                }

                HStack(spacing: 8) {
                    Text("Device \(AppConfig.deviceID.prefix(8))")
                        .font(CDS.mono(11))
                        .foregroundStyle(CDS.inkSecondary)
                    Text("·")
                        .foregroundStyle(CDS.inkSecondary)
                    Text(AppConfig.deviceName)
                        .font(CDS.body(11))
                        .foregroundStyle(CDS.inkSecondary)
                    Text("·")
                        .foregroundStyle(CDS.inkSecondary)
                    Text("\(database.entries.count) rows local")
                        .font(CDS.mono(11, weight: .bold))
                        .foregroundStyle(CDS.ink)
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .background(CDS.surfaceSunken.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.refreshAvailability(); hasLogs = !SyncLogs.files().isEmpty }
        .sheet(isPresented: $showingLogs) { ShareSheet(items: SyncLogs.files()) }
    }

    // MARK: - On-Device AI Model

    private var modelCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "ON-DEVICE AI MODEL")
                        Text(model.onDeviceModelName)
                            .font(CDS.body(15, weight: .semibold))
                            .foregroundStyle(CDS.ink)
                    }
                    Spacer()
                    Badge(
                        text: model.availability.label,
                        color: model.availability == .ready ? CDS.success : CDS.amber,
                        filled: model.availability == .ready
                    )
                }

                Text(modelStatement)
                    .font(CDS.body(12))
                    .foregroundStyle(CDS.inkSecondary)

                Toggle(isOn: $model.keepLoaded) {
                    Text("Keep model warm in memory")
                        .font(CDS.body(13, weight: .medium))
                }
                .tint(CDS.success)
            }
        }
    }

    private var modelStatement: String {
        #if targetEnvironment(simulator)
        return "Simulator mode: rule-based parser active. Hardware Foundation Models run on device."
        #else
        switch model.availability {
        case .ready:
            return "Foundation Models ready · On-device vision, barcode parsing & summarization."
        case .notReady:
            return "Model download required · Connect to Wi-Fi to initialize assets."
        case .notEligible, .intelligenceOff, .unsupportedOS:
            return "Apple Intelligence unavailable · Check device compatibility and region settings."
        }
        #endif
    }

    // MARK: - Capture Options

    private var captureOptions: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "CAPTURE SETTINGS")
                Toggle(isOn: $settings.readCountsAloud) {
                    Text("Read counts aloud")
                        .font(CDS.body(13, weight: .medium))
                }
                .tint(CDS.success)

                Toggle(isOn: $settings.flagLowConfidence) {
                    Text("Flag low-confidence counts")
                        .font(CDS.body(13, weight: .medium))
                }
                .tint(CDS.success)

                Stepper(value: $settings.idleStopSeconds, in: 0...120, step: 5) {
                    HStack {
                        Text("Voice silence auto-stop")
                            .font(CDS.body(13, weight: .medium))
                        Spacer()
                        Text(settings.idleStopSeconds == 0 ? "Off" : "\(settings.idleStopSeconds)s")
                            .font(CDS.mono(12, weight: .bold))
                            .foregroundStyle(CDS.ink)
                    }
                }
            }
        }
    }

    // MARK: - Peer-to-Peer Sync

    private var peerCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "OFFLINE PEER-TO-PEER SYNC")
                        Text(multipeer.isEnabled ? "Local Mesh Active" : "Mesh Sync Off")
                            .font(CDS.body(14, weight: .semibold))
                            .foregroundStyle(CDS.ink)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { multipeer.isEnabled }, set: { on in
                        UserDefaults.standard.set(on, forKey: "tally.p2p")
                        on ? multipeer.start(database: database) : multipeer.stop()
                    })).labelsHidden().tint(CDS.success)
                }

                HStack(spacing: 6) {
                    Badge(
                        text: multipeer.isEnabled ? "Bonjour + BLE" : "Disabled",
                        color: multipeer.isEnabled ? CDS.success : CDS.inkSecondary,
                        filled: false
                    )
                    Badge(
                        text: "Group: \(AppConfig.peerGroupID)",
                        color: CDS.inkSecondary,
                        filled: false
                    )
                    Spacer()
                    if multipeer.isEnabled {
                        Text("\(multipeer.documentsExchanged) docs exchanged")
                            .font(CDS.mono(11))
                            .foregroundStyle(CDS.inkSecondary)
                    }
                }

                if let e = multipeer.lastError {
                    Text(e).font(CDS.body(11)).foregroundStyle(CDS.red700)
                }

                if multipeer.isEnabled {
                    if multipeer.peers.isEmpty {
                        Text("No nearby peers detected · Searching...")
                            .font(CDS.body(12))
                            .foregroundStyle(CDS.inkSecondary)
                    } else {
                        ForEach(multipeer.peers) { p in
                            HStack {
                                Circle()
                                    .fill(p.online ? CDS.success : CDS.inkSecondary.opacity(0.4))
                                    .frame(width: 8, height: 8)
                                Text(String(p.id.prefix(12)))
                                    .font(CDS.mono(12, weight: .medium))
                                    .foregroundStyle(CDS.ink)
                                Text(p.transport)
                                    .font(CDS.body(11))
                                    .foregroundStyle(CDS.inkSecondary)
                                Spacer()
                                Badge(
                                    text: !p.online ? "Offline" : (p.syncing ? "Syncing" : "Synced"),
                                    color: !p.online ? CDS.inkSecondary : (p.syncing ? CDS.info : CDS.success)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cloud Sync (Capella App Services)

    private var cloudCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "CAPELLA CLOUD SYNC")
                        Text(authState.isCloudSignedIn ? "App Services Connected" : "Cloud Sync")
                            .font(CDS.body(14, weight: .semibold))
                            .foregroundStyle(CDS.ink)
                    }
                    Spacer()
                    if authState.isCloudSignedIn {
                        Badge(
                            text: replication.syncStatus.label,
                            color: replication.syncStatus.isError ? CDS.red700 : CDS.success,
                            filled: true
                        )
                    } else {
                        Badge(text: "Not Signed In", color: CDS.inkSecondary, filled: false)
                    }
                }

                if !AppConfig.isEndpointConfigured {
                    Text("Endpoint not configured · Run setup-capella.sh to provision")
                        .font(CDS.body(12))
                        .foregroundStyle(CDS.inkSecondary)
                } else if authState.isCloudSignedIn {
                    HStack(spacing: 6) {
                        Badge(text: "@\(authState.username)", color: authState.currentRole.accentColor, filled: true)
                        Badge(text: "Team: \(authState.team)", color: CDS.inkSecondary, filled: false)
                    }

                    Text(AppConfig.appServicesEndpointURL.host ?? AppConfig.appServicesEndpointURL.absoluteString)
                        .font(CDS.mono(11))
                        .foregroundStyle(CDS.inkSecondary)
                        .lineLimit(1)
                        .textSelection(.enabled)

                    if let e = replication.lastSyncError {
                        Text(e).font(CDS.body(11)).foregroundStyle(CDS.red700)
                    }

                    Toggle(isOn: Binding(get: { !replication.isManuallyPaused }, set: { $0 ? reconnect() : replication.pause() })) {
                        Text(replication.isManuallyPaused ? "Simulated Offline" : "Live Sync Active")
                            .font(CDS.body(13, weight: .medium))
                    }
                    .tint(CDS.success)

                    Button("Sign out of cloud", role: .destructive) {
                        authState.signOutCloud()
                    }
                    .font(CDS.body(13, weight: .semibold))
                } else {
                    TextField("App User (manager or bob)", text: $cloudUser)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)

                    SecureField("Password", text: $cloudPass)
                        .textFieldStyle(.roundedBorder)

                    TextField("Crew / Team", text: $authState.team)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)

                    if let cloudError {
                        Text(cloudError).font(CDS.body(11)).foregroundStyle(CDS.red700)
                    }

                    Button("Sign in to Capella") {
                        do {
                            try authState.signInCloud(username: cloudUser, password: cloudPass)
                            cloudError = nil
                            cloudPass = ""
                        } catch {
                            cloudError = error.localizedDescription
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(cloudUser.isEmpty || cloudPass.isEmpty)
                }
            }
            .font(CDS.body(14))
        }
    }

    private func reconnect() {
        guard let password = authState.storedPassword, !password.isEmpty else {
            authState.signOutCloud()
            return
        }
        let user = authState.cloudUser.isEmpty ? authState.username : authState.cloudUser
        try? ReplicationManager.shared.start(username: user, password: password, database: database)
    }
}
