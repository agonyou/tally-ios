//  ColdChainNotifier.swift
//  Notifications for the cold-chain follow-up, all local (no push server):
//  - Food-safety reminders for the store crew, every AppConfig.coldChainReminderMinutes from
//    Nomad's alert while a truck's case is open. Scheduled ahead on the phone, so they fire with
//    the app closed; rescheduled whenever the case changes, so the wording follows it; removed
//    once the manager acknowledges.
//  - A notice when someone else logs something for you: a request (driver), a reply or an
//    acknowledgement (store crew), a case sent up (manager). These arrive with sync, so only while
//    the app runs or was recently in the background.

import Foundation
import Combine
import UserNotifications

/// When the food-safety clock for an alert started. Nomad's alert carries a date but no time of
/// day, so the phone keeps the moment it first had the alert (or the alert's created_at, when
/// Nomad sends one).
enum ColdChainClock {
    static func start(for alert: ProposalDoc) -> Date {
        if let created = alert.createdAt { return created }
        let key = "tally.coldChainAlertSeen.\(alert.id)"
        if let seen = UserDefaults.standard.object(forKey: key) as? Date { return seen }
        let now = Date()
        UserDefaults.standard.set(now, forKey: key)
        return now
    }

    static func minutes(since start: Date, now: Date = Date()) -> Int { max(0, Int(now.timeIntervalSince(start) / 60)) }

    static func elapsedText(since start: Date, now: Date = Date()) -> String {
        let mins = max(0, Int(now.timeIntervalSince(start) / 60))
        if mins >= 1440 {
            let days = mins / 1440
            return "\(days) day\(days == 1 ? "" : "s") ago"
        } else if mins >= 60 {
            let hours = mins / 60
            return "\(hours)h ago"
        } else {
            return "\(mins) min since Nomad's alert"
        }
    }
}

@MainActor
final class ColdChainNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ColdChainNotifier()

    private let center = UNUserNotificationCenter.current()
    private var subscriptions: Set<AnyCancellable> = []
    private weak var database: DatabaseManager?
    private weak var auth: AuthState?
    // The reschedule in flight, per kind. A new one cancels it and waits for it, so an older pass
    // never adds reminders after a newer one cleared them (say, once the manager acknowledged).
    private var truckReminderTask: Task<Void, Never>?
    private var caseReminderTask: Task<Void, Never>?
    nonisolated private static let reminderPrefix = "cc-remind-"
    private static let seenKey = "tally.coldChainNotified"

    func start(database: DatabaseManager, auth: AuthState) {
        guard self.database == nil else { return }
        self.database = database; self.auth = auth
        center.delegate = self
        Publishers.CombineLatest3(database.$coldChainEvents, database.$refrigEvents, database.$proposals)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _, _, _ in self?.refresh() }
            .store(in: &subscriptions)
    }

    /// Ask once, when there is something to notify about.
    func requestPermissionIfNeeded() {
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    func refresh() {
        guard let database else { return }
        let alert = database.coldChainAlert
        let involved = alert != nil && AppConfig.currentStoreID != nil
            || AppConfig.currentTruckID != nil || auth?.isAdmin == true
            || AppConfig.currentStoreID.flatMap { database.refrigerationAlert(store: $0) } != nil
        if involved { requestPermissionIfNeeded() }
        scheduleReminders(alert: alert, database: database)
        scheduleCaseReminders(database: database)
        announceNewEvents(database.coldChainEvents)
        announceNewCaseEvents(database.refrigEvents)
    }

    // MARK: - Store case reminders (a refrigeration alert's real excursions)

    nonisolated private static let caseReminderPrefix = "rf-remind-"
    private static let caseSeenKey = "tally.refrigNotified"
    private static let caseReminderBudget = 48

    private func scheduleCaseReminders(database: DatabaseManager) {
        let previous = caseReminderTask
        previous?.cancel()
        caseReminderTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.caseReminderPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard let store = AppConfig.currentStoreID, auth?.isAdmin != true,
                  let alert = database.refrigerationAlert(store: store) else { return }
            let start = ColdChainClock.start(for: alert)
            let stop = start.addingTimeInterval(TimeInterval(AppConfig.refrigReminderWindowHours * 3600))
            let now = Date()
            guard now < stop else { return }
            let open = alert.iotFindings.filter { $0.diagnosis == "real_excursion" }.compactMap { f -> (ProposalDoc.StoreIoTFinding, RefrigKey, RefrigCase)? in
                let key = RefrigKey(storeID: store, deviceID: f.deviceID, day: alert.day, alertID: alert.id)
                let c = database.refrigCase(key)
                return c.status.isOpen ? (f, key, c) : nil
            }
            guard !open.isEmpty else { return }
            // Schedule the whole window ahead, so reminders keep coming with the app closed. iOS keeps
            // at most 64 pending; truck reminders take 8 per alert, so store cases share 48.
            let every = AppConfig.coldChainReminderMinutes
            let fillWindow = Int((stop.timeIntervalSince(now) / TimeInterval(every * 60)).rounded(.up))
            let perCase = min(fillWindow, Self.caseReminderBudget / open.count)
            for (f, key, c) in open {
                let name = f.name.isEmpty ? f.deviceID : f.name
                let fires = ColdChainReminder.fireDates(start: start, now: now, everyMinutes: every, count: perCase)
                    .filter { $0 <= stop }
                for (i, fire) in fires.enumerated() {
                    let content = UNMutableNotificationContent()
                    guard !Task.isCancelled else { return }
                    content.title = "Food safety check"
                    content.body = RefrigReminder.text(name: name, start: start, fire: fire, c: c)
                    content.sound = .default
                    content.threadIdentifier = key.caseID
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
                    let request = UNNotificationRequest(identifier: "\(Self.caseReminderPrefix)\(f.deviceID)-\(i)", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                    try? await center.add(request)
                }
            }
        }
    }

    private func announceNewCaseEvents(_ events: [RefrigEvent]) {
        let defaults = UserDefaults.standard
        let ids = Set(events.map(\.id))
        guard let seenList = defaults.stringArray(forKey: Self.caseSeenKey) else {
            defaults.set(Array(ids), forKey: Self.caseSeenKey)
            return
        }
        let seen = Set(seenList)
        let me = auth?.username ?? ""
        let isAdmin = auth?.isAdmin == true
        for e in events where !seen.contains(e.id) && e.by != me {
            let body: String
            switch e.kind {
            case .ack where AppConfig.currentStoreID == e.storeID:
                body = "Your manager acknowledged the \(e.deviceID) follow-up" + (e.note.isEmpty ? "." : ": \(e.note)")
            case .escalate where isAdmin:
                body = "\(e.by) at \(e.storeID) sent you the \(e.deviceID) follow-up" + (e.note.isEmpty ? "." : ": \(e.note)")
            default: continue
            }
            let content = UNMutableNotificationContent()
            content.title = "Case follow-up · \(e.deviceID)"
            content.body = body
            content.sound = .default
            content.threadIdentifier = e.caseID
            let request = UNNotificationRequest(identifier: "rf-event-\(e.id)", content: content, trigger: nil)
            Task { try? await center.add(request) }
        }
        defaults.set(Array(seen.union(ids)), forKey: Self.caseSeenKey)
    }

    // MARK: - Food-safety reminders

    private func scheduleReminders(alert: ProposalDoc?, database: DatabaseManager) {
        let previous = truckReminderTask
        previous?.cancel()
        truckReminderTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard let alert, let store = AppConfig.currentStoreID else { return }
            let start = ColdChainClock.start(for: alert)
            for truck in alert.alerts {
                let key = ColdChainKey(truckID: truck.truckID, day: alert.day, storeID: store, alertID: alert.id)
                let status = database.coldChainCase(key).status
                guard status.isOpen else { continue }
                let fires = ColdChainReminder.fireDates(start: start, now: Date(),
                                                       everyMinutes: AppConfig.coldChainReminderMinutes, count: 8)
                for (i, fire) in fires.enumerated() {
                    let content = UNMutableNotificationContent()
                    guard !Task.isCancelled else { return }
                    content.title = "Cold-chain check"
                    content.body = ColdChainReminder.text(truckID: truck.truckID, start: start, fire: fire, status: status)
                    content.sound = .default
                    content.threadIdentifier = key.caseID
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
                    let request = UNNotificationRequest(identifier: "\(Self.reminderPrefix)\(truck.truckID)-\(i)", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                    try? await center.add(request)
                }
            }
        }
    }

    // MARK: - Someone else logged something for you

    private func announceNewEvents(_ events: [ColdChainEvent]) {
        let defaults = UserDefaults.standard
        let ids = Set(events.map(\.id))
        guard let seenList = defaults.stringArray(forKey: Self.seenKey) else {
            // First run: what is already here is not news.
            defaults.set(Array(ids), forKey: Self.seenKey)
            return
        }
        let seen = Set(seenList)
        let me = auth?.username ?? ""
        for e in events where !seen.contains(e.id) && e.by != me {
            guard let body = Self.notice(for: e) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Cold-chain · \(e.truckID)"
            content.body = body
            content.sound = .default
            content.threadIdentifier = e.caseID
            let request = UNNotificationRequest(identifier: "cc-event-\(e.id)", content: content, trigger: nil)
            Task { try? await center.add(request) }
        }
        defaults.set(Array(seen.union(ids)), forKey: Self.seenKey)
    }

    /// What this phone should hear about an event, if anything.
    static func notice(for e: ColdChainEvent) -> String? {
        let isAdmin = UserDefaults.standard.string(forKey: "tally.cloudUser") == AppConfig.managerUsername
        switch e.kind {
        case .request where AppConfig.currentTruckID == e.truckID:
            return "\(e.storeID) asks you to confirm the reefer temperature" + (e.note.isEmpty ? "." : ": \(e.note)")
        case .reply where AppConfig.currentStoreID == e.storeID:
            let temp = e.reeferTempF.map { "\(ColdChainEvent.degrees($0)) °F" } ?? "a reading"
            return "Driver \(e.by) reported \(temp)" + (e.note.isEmpty ? "." : ": \(e.note)")
        case .ack where AppConfig.currentStoreID == e.storeID:
            return "Your manager acknowledged the \(e.truckID) follow-up."
        case .escalate where isAdmin:
            return "\(e.by) at \(e.storeID) sent you the \(e.truckID) follow-up" + (e.note.isEmpty ? "." : ": \(e.note)")
        default:
            return nil
        }
    }

    // Show notifications while the app is open too.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
