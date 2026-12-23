//  AuthState.swift
//  Capella (cloud) credentials — optional. The app works without signing in;
//  the Model & sync screen turns cloud sync on by signing in as an App User.
//  A sign-in lasts until "Sign out of cloud": the username is kept in UserDefaults and the
//  password in the Keychain, and the app reconnects with them at launch.

import Foundation
import SwiftUI

enum UserRole: String, CaseIterable, Identifiable {
    case manager = "Store Manager"
    case crew = "Bob (Store Crew)"
    case driver = "Marcus (Driver)"

    var id: String { rawValue }

    var defaultUsername: String {
        switch self {
        case .manager: return "manager"
        case .crew: return "bob"
        case .driver: return "marcus"
        }
    }

    var defaultTeam: String {
        switch self {
        case .manager, .crew: return "store-001"
        case .driver: return "truck-TRK-101"
        }
    }

    var icon: String {
        switch self {
        case .manager: return "person.badge.shield.checkmark.fill"
        case .crew: return "person.fill"
        case .driver: return "truck.box.fill"
        }
    }

    var perspectiveDescription: String {
        switch self {
        case .manager: return "Full Oversight · Can Enact & Respond"
        case .crew: return "Floor Execution · Can Restock & Report"
        case .driver: return "In-Transit Logistics · Telematics"
        }
    }

    var shortTitle: String {
        switch self {
        case .manager: return "Store Manager · Oversight"
        case .crew: return "Bob · Store Crew"
        case .driver: return "Marcus · Fleet Driver"
        }
    }

    var accentColor: Color {
        switch self {
        case .manager: return CDS.ink
        case .crew: return CDS.amber
        case .driver: return CDS.info
        }
    }
}

@MainActor
final class AuthState: ObservableObject {
    @Published private(set) var isCloudSignedIn = false
    @Published private(set) var username = UserDefaults.standard.string(forKey: "tally.persona") ?? AppConfig.managerUsername
    @Published var team: String = UserDefaults.standard.string(forKey: "tally.team") ?? AppConfig.defaultTeam {
        didSet { UserDefaults.standard.set(team, forKey: "tally.team") }
    }
    @Published var isRolePickerPresented: Bool = false

    var currentRole: UserRole {
        let name = username.trimmingCharacters(in: .whitespaces).lowercased()
        if team.hasPrefix("truck-") || name == "marcus" {
            return .driver
        }
        if name == AppConfig.managerUsername.lowercased() {
            return .manager
        }
        return .crew
    }

    var isAdmin: Bool {
        let name = username.trimmingCharacters(in: .whitespaces).lowercased()
        guard !name.isEmpty else { return false }
        return name == AppConfig.managerUsername.lowercased()
    }

    var storedPassword: String? {
        let targetUser = cloudUser.isEmpty ? username : cloudUser
        guard !targetUser.isEmpty else { return nil }
        return KeychainHelper.load(for: targetUser)
    }

    /// Who this phone is signed in to the cloud as, which may differ from the persona on screen.
    var cloudUser: String { UserDefaults.standard.string(forKey: Self.userKey) ?? "" }

    /// Why a signed event (enact, signify) cannot sync from this phone right now, or nil if it can.
    /// The endpoint only accepts events signed by the signed-in user, so a persona switch alone
    /// is not enough.
    var signingProblem: String? {
        if !isCloudSignedIn || cloudUser.isEmpty { return "Sign in under Model & sync so this syncs to the store and Nomad." }
        if cloudUser.lowercased() != username.lowercased() {
            return "You're viewing as \(username) but signed in as \(cloudUser). Sign in as \(username) under Model & sync to do this."
        }
        return nil
    }
    private static let userKey = "tally.cloudUser"
    private static let personaKey = "tally.persona"

    func switchPersona(to role: UserRole) {
        self.username = role.defaultUsername
        self.team = role.defaultTeam
        UserDefaults.standard.set(team, forKey: "tally.team")
        UserDefaults.standard.set(username, forKey: Self.personaKey)
    }

    /// At launch: reconnect as the last signed-in user, if their password is in the Keychain.
    func resumeCloud() {
        #if DEBUG
        // `-tallyViewAs manager` (or a driver's name): act as that user locally, with no cloud
        // sync, to see the manager's or driver's screens. Used for screenshots.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-tallyViewAs"), i + 1 < args.count {
            let roleArg = args[i + 1].lowercased()
            if roleArg == "bob" {
                switchPersona(to: .crew)
            } else if roleArg == "marcus" || roleArg.hasPrefix("truck") {
                switchPersona(to: .driver)
            } else {
                switchPersona(to: .manager)
            }
            return
        }
        if let i = args.firstIndex(of: "-tallySignIn"), i + 2 < args.count {
            try? signInCloud(username: args[i + 1], password: args[i + 2])
            return
        }
        #endif
        if let stored = UserDefaults.standard.string(forKey: Self.personaKey), !stored.isEmpty, username.isEmpty {
            username = stored
        }
        guard !isCloudSignedIn, AppConfig.isEndpointConfigured,
              let user = UserDefaults.standard.string(forKey: Self.userKey), !user.isEmpty,
              let password = KeychainHelper.load(for: user), !password.isEmpty,
              (try? ReplicationManager.shared.start(username: user, password: password, database: DatabaseManager.shared)) != nil
        else { return }
        username = user
        isCloudSignedIn = true
    }

    func signInCloud(username: String, password: String) throws {
        let user = username.trimmingCharacters(in: .whitespaces)
        guard !user.isEmpty, !password.isEmpty else { throw LoginError.missingCredentials }
        guard AppConfig.isEndpointConfigured else { throw LoginError.noEndpoint }
        // Start first: a sign-in that fails leaves no stored password and no username behind.
        try ReplicationManager.shared.start(username: user, password: password, database: DatabaseManager.shared)
        KeychainHelper.save(password: password, for: user)
        UserDefaults.standard.set(user, forKey: Self.userKey)
        self.username = user
        isCloudSignedIn = true
    }

    func signOutCloud() {
        ReplicationManager.shared.stop()
        let targetUser = cloudUser.isEmpty ? (UserDefaults.standard.string(forKey: Self.userKey) ?? username) : cloudUser
        if !targetUser.isEmpty {
            KeychainHelper.delete(for: targetUser)
        }
        UserDefaults.standard.removeObject(forKey: Self.userKey)
        isCloudSignedIn = false
        if let stored = UserDefaults.standard.string(forKey: Self.personaKey), !stored.isEmpty {
            username = stored
        } else {
            username = ""
        }
    }
}

enum LoginError: LocalizedError {
    case missingCredentials, noEndpoint
    var errorDescription: String? {
        switch self {
        case .missingCredentials: return "Enter a username and password."
        case .noEndpoint: return "No App Services endpoint in Info.plist — run setup-capella.sh first."
        }
    }
}
