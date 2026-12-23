//  Theme.swift
//  Couchbase Design System tokens, per the Tally design handoff.
//  Cream page, near-black text, red used like a highlighter (one solid-red element per screen).

import SwiftUI

enum CDS {
    // Surfaces & lines
    static let surfaceSunken = Color(hex: 0xFFFAF2)
    static let surface       = Color.white
    static let borderSubtle  = Color(hex: 0xE8DFD2)
    static let borderCard    = Color(hex: 0xC9BBA6) // Strong card border for white-on-cream (1.84:1 contrast)
    // Text
    static let ink           = Color(hex: 0x1C1917)
    static let inkSecondary  = Color(hex: 0x5A554F)
    // Brand
    static let red           = Color(hex: 0xEC1D24)
    static let red700        = Color(hex: 0xB3161B)
    // Status
    static let success       = Color(hex: 0x15803D)
    static let successText   = Color(hex: 0x166534)
    static let info          = Color(hex: 0x33556E)
    static let amber         = Color(hex: 0xF0A500)
    static let amberSoft     = Color(hex: 0xFEC578)
    static let amberTint     = Color(hex: 0xFFF4DE)
    static let amberText     = Color(hex: 0xC2410C)
    // Agent (Celios Nomad only)
    static let agent         = Color(hex: 0x4F46E5)
    // Radii
    static let cardRadius: CGFloat = 16
    static let rowRadius: CGFloat  = 12

    // Type. Figtree display, Open Sans body, JetBrains Mono for counts/locations/identifiers.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold, relativeTo: Font.TextStyle = .title) -> Font {
        let name: String
        switch weight {
        case .heavy, .black: name = "Figtree-ExtraBold"
        case .bold:          name = "Figtree-Bold"
        case .semibold:      name = "Figtree-SemiBold"
        default:             name = "Figtree-Regular"
        }
        return .custom(name, size: size, relativeTo: relativeTo)
    }
    static func body(_ size: CGFloat = 16, weight: Font.Weight = .regular, relativeTo: Font.TextStyle = .body) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "OpenSans-Bold"
        case .semibold:             name = "OpenSans-SemiBold"
        default:                    name = "OpenSans-Regular"
        }
        return .custom(name, size: size, relativeTo: relativeTo)
    }
    static func mono(_ size: CGFloat = 16, weight: Font.Weight = .regular, relativeTo: Font.TextStyle = .body) -> Font {
        let name: String
        switch weight {
        case .semibold, .bold, .heavy, .black: name = "JetBrainsMono-SemiBold"
        case .medium:                          name = "JetBrainsMono-Medium"
        default:                               name = "JetBrainsMono-Regular"
        }
        return .custom(name, size: size, relativeTo: relativeTo)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

// MARK: - Reusable pieces

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    var tint: Color = CDS.surface
    var border: Color = CDS.borderCard
    var dashed = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint, in: RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CDS.cardRadius, style: .continuous)
                    .strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: dashed ? [5, 4] : []))
            )
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(CDS.body(12, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(CDS.inkSecondary)
    }
}

struct Badge: View {
    let text: String
    var icon: String? = nil
    var color: Color = CDS.inkSecondary
    var filled = false
    var mono = false
    var body: some View {
        let textColor: Color = {
            if filled {
                return color == CDS.amber ? CDS.ink : .white
            } else if color == CDS.success {
                return CDS.successText
            } else if color == CDS.amber {
                return CDS.amberText
            } else {
                return color
            }
        }()
        let bgOpacity: Double = color == CDS.success ? 0.08 : 0.10
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(mono ? CDS.mono(12, weight: .medium) : CDS.body(12, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.75)   // a badge never wraps
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(filled ? color : color.opacity(bgOpacity), in: Capsule())
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CDS.body(15, weight: .semibold))
            .foregroundStyle(prominent ? .white : CDS.ink)
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .frame(maxWidth: .infinity)
            .background(prominent ? CDS.red : CDS.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? .clear : CDS.borderCard))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var tint: Color = CDS.ink
    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value)
                    .font(CDS.mono(28, weight: .bold, relativeTo: .title))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(label)
                    .font(CDS.body(14, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(CDS.inkSecondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A two-line prose summary with an expandable "Details" toggle to keep dense screens scannable.
struct ExpandableProse: View {
    let text: String
    var lineLimit: Int = 2
    @State private var isExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(CDS.body(16, weight: .medium))
                .foregroundStyle(CDS.ink)
                .lineLimit(isExpanded ? nil : lineLimit)
                .fixedSize(horizontal: false, vertical: true)

            if text.count > 70 {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "Less" : "Details")
                            .font(CDS.body(14, weight: .semibold))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(CDS.info)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ScreenHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(CDS.display(28, weight: .heavy)).tracking(-0.5).foregroundStyle(CDS.ink)
            if let subtitle { Text(subtitle).font(CDS.body(13)).foregroundStyle(CDS.inkSecondary) }
        }
    }
}

// MARK: - Role Avatar Menu (Shared across Store Hub, Cold Chain, etc.)
// Note: "Demo: view as" is an intended presentation/demo control preserved in release
// builds to allow seamless on-device switching between Bob (crew), Store Manager, and Marcus (driver)
// during live rehearsals and conference presentations without signing out.

struct RoleAvatarMenu: View {
    @EnvironmentObject private var auth: AuthState
    var path: Binding<NavigationPath>? = nil

    var body: some View {
        Menu {
            Section("Demo: view as") {
                Button {
                    auth.switchPersona(to: .crew)
                } label: {
                    HStack {
                        Text("Store Crew (Bob)")
                        if auth.currentRole == .crew {
                            Image(systemName: "checkmark")
                        }
                    }
                }

                Button {
                    auth.switchPersona(to: .manager)
                } label: {
                    HStack {
                        Text("Store Manager")
                        if auth.currentRole == .manager {
                            Image(systemName: "checkmark")
                        }
                    }
                }

                Button {
                    auth.switchPersona(to: .driver)
                } label: {
                    HStack {
                        Text("Truck Driver (Marcus)")
                        if auth.currentRole == .driver {
                            Image(systemName: "checkmark")
                        }
                    }
                }

                Button {
                    auth.isRolePickerPresented = true
                } label: {
                    Label("More Roles & Personas...", systemImage: "person.2")
                }
            }

            Section("Account") {
                if auth.isCloudSignedIn {
                    Button(role: .destructive) {
                        auth.signOutCloud()
                    } label: {
                        Label("Sign Out (\(auth.username))", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        auth.isRolePickerPresented = true
                    } label: {
                        Label("Sign In to Cloud...", systemImage: "icloud.and.arrow.up")
                    }
                }
                if let path {
                    Button {
                        path.wrappedValue.append(Route.modelSync)
                    } label: {
                        Label("Model & Sync Settings", systemImage: "cpu")
                    }
                }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(auth.currentRole.accentColor.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: auth.currentRole.icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(auth.currentRole.accentColor)
            }
            .overlay(Circle().strokeBorder(auth.currentRole.accentColor.opacity(0.35)))
            .accessibilityLabel("Demo persona switcher. Current role: \(auth.username.isEmpty ? "Store Manager" : auth.username).")
        }
        .accessibilityLabel("Profile & Demo Roles. Active: \(auth.currentRole.rawValue)")
    }
}

// MARK: - Sync State Pill (Prompt 4)

enum SyncPillState: Equatable {
    case offline(pending: Int)
    case syncing
    case syncedJustNow
    case signInToSync

    var title: String {
        switch self {
        case .offline(let count): return "Offline · \(count) pending"
        case .syncing:            return "Syncing"
        case .syncedJustNow:      return "Synced just now"
        case .signInToSync:       return "Sign in to sync"
        }
    }
}

struct SyncStatePill: View {
    @Binding var path: NavigationPath
    @EnvironmentObject private var replication: ReplicationManager
    @EnvironmentObject private var auth: AuthState
    @EnvironmentObject private var session: CaptureSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if DEBUG
    @State private var simulatedTransitionState: SyncPillState? = nil
    #endif

    private var currentState: SyncPillState {
        #if DEBUG
        if let sim = simulatedTransitionState {
            return sim
        }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-tallyPending3") {
            return .offline(pending: 3)
        }
        if args.contains("-tallySyncing") {
            return .syncing
        }
        if args.contains("-tallySynced") {
            return .syncedJustNow
        }
        if args.contains("-tallySignIn") {
            return .signInToSync
        }
        #endif

        if !auth.isCloudSignedIn {
            return .signInToSync
        }

        if replication.syncStatus == .offline || replication.isManuallyPaused {
            let pending = max(session.sessionRows.count, 0)
            return .offline(pending: pending)
        }

        switch replication.syncStatus {
        case .syncing, .connecting:
            return .syncing
        case .idle:
            return .syncedJustNow
        case .offline:
            let pending = max(session.sessionRows.count, 0)
            return .offline(pending: pending)
        case .error(let msg):
            let lower = msg.lowercased()
            if lower.contains("offline") || lower.contains("unreachable") || lower.contains("network") || lower.contains("connect") {
                return .offline(pending: max(session.sessionRows.count, 0))
            }
            return .offline(pending: max(session.sessionRows.count, 0))
        }
    }

    var body: some View {
        Button {
            path.append(Route.modelSync)
        } label: {
            HStack(spacing: 6) {
                switch currentState {
                case .offline(let pending):
                    Circle()
                        .fill(CDS.inkSecondary)
                        .frame(width: 7, height: 7)
                    HStack(spacing: 3) {
                        Text("Offline")
                            .font(CDS.mono(14, weight: .medium, relativeTo: .subheadline))
                            .foregroundStyle(CDS.inkSecondary)
                        Text("·")
                            .font(CDS.mono(14, weight: .medium, relativeTo: .subheadline))
                            .foregroundStyle(CDS.inkSecondary)
                        Text("\(pending) pending")
                            .font(CDS.mono(14, weight: .bold, relativeTo: .subheadline))
                            .foregroundStyle(CDS.amberText)
                    }

                case .syncing:
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CDS.amberText)
                    Text("Syncing")
                        .font(CDS.mono(14, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(CDS.ink)

                case .syncedJustNow:
                    Circle()
                        .fill(CDS.success)
                        .frame(width: 7, height: 7)
                    Text("Synced just now")
                        .font(CDS.mono(14, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(CDS.ink)

                case .signInToSync:
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 13))
                        .foregroundStyle(CDS.inkSecondary)
                    Text("Sign in to sync")
                        .font(CDS.mono(14, weight: .medium, relativeTo: .subheadline))
                        .foregroundStyle(CDS.inkSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CDS.inkSecondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(CDS.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(CDS.borderCard))
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Rectangle())
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint("Navigates to sync and connection settings")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: currentState)
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-tallyDemoSyncTransition") {
                Task { @MainActor in
                    simulatedTransitionState = .offline(pending: 3)
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if reduceMotion {
                        simulatedTransitionState = .syncing
                    } else {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            simulatedTransitionState = .syncing
                        }
                    }
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if reduceMotion {
                        simulatedTransitionState = .syncedJustNow
                    } else {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            simulatedTransitionState = .syncedJustNow
                        }
                    }
                }
            }
            #endif
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("TallySyncPillState"))) { notif in
            if let s = notif.object as? SyncPillState {
                withAnimation(.easeInOut(duration: 0.14)) {
                    simulatedTransitionState = s
                }
            }
        }
        #endif
    }

    private var accessibilityTitle: String {
        switch currentState {
        case .offline(let pending):
            return "Sync status: Offline, \(pending) changes pending"
        case .syncing:
            return "Sync status: Syncing in progress"
        case .syncedJustNow:
            return "Sync status: Synced just now"
        case .signInToSync:
            return "Sync status: Not signed in, sign in to sync"
        }
    }
}
