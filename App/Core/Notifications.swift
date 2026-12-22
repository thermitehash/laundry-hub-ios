import Foundation
import HAClient
import LaundryAPI
import Store
import UIKit
import UserNotifications

/// v0.3 local notifications: the fit question (5 buttons + Skip + Pause 30 days),
/// the pile reminder (Back to closet / To laundry), today's outfit (morning or
/// before the shift) and returns still open after 14 days.
///
/// The app plans them from synced data (`NotificationPlanner`), so they work
/// without the Home Assistant companion app. People Home Assistant already
/// notifies are skipped in Automatic mode, so nothing arrives twice. Bodies hold
/// garment names and the server's neutral question text only: never weight,
/// measurements, fit answers or scores.
@MainActor
final class NotificationsController {
    private weak var model: AppModel?
    private let center = UNUserNotificationCenter.current()
    private let delegate = NotificationDelegate()
    private var replanTask: Task<Void, Never>?
    private let deliveredKey = "deliveredNotificationIDs"
    /// Prefixes this controller owns; anything else (e.g. the badge) is left alone.
    private static let prefixes = ["fit|", "pile|", "sug|", "tryon|", "care|", "load|"]

    init() {}

    func attach(_ model: AppModel) {
        self.model = model
        center.delegate = delegate
        center.setNotificationCategories(Self.categories)
    }

    static var categories: Set<UNNotificationCategory> {
        func category(_ id: String, _ actions: [(id: String, title: String)]) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions.map { UNNotificationAction(identifier: $0.id, title: $0.title) },
                                   intentIdentifiers: [], options: [])
        }
        return [
            category(NotificationCategory.fitTightness, NotificationCategory.fitActions),
            category(NotificationCategory.fitStillFits, NotificationCategory.stillFitsActions),
            category(NotificationCategory.pile, NotificationCategory.pileActions),
            category(NotificationCategory.suggestion, NotificationCategory.suggestionActions),
            category(NotificationCategory.suggestionPlain, []),
            category(NotificationCategory.tryon, NotificationCategory.tryonActions),
            category(NotificationCategory.care, NotificationCategory.careActions),
            category(NotificationCategory.loadWash, NotificationCategory.loadWashActions),
            category(NotificationCategory.loadDone, NotificationCategory.loadDoneActions),
        ]
    }

    /// Plan again soon (data changed). Coalesces bursts of changes.
    func replanSoon() {
        replanTask?.cancel()
        replanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.replan()
        }
    }

    func replan(requestPermission: Bool = false) {
        guard let model, model.phase == .signedIn else { return }
        let plan = currentPlan()
        Task {
            if requestPermission || !plan.isEmpty {
                let settings = await center.notificationSettings()
                if settings.authorizationStatus == .notDetermined {
                    guard requestPermission || model.settings.notificationMode == .on else { return }
                    _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                }
            }
            await apply(plan)
        }
    }

    func currentPlan(now: Date = .now) -> [PlannedNotification] {
        guard let model else { return [] }
        let store = model.store
        return NotificationPlanner.plan(.init(
            garments: store.garments, owners: store.feedOwners, settings: store.meta.owners,
            suggestions: store.meta.suggestions, tryons: store.meta.tryons, permissions: store.permissions,
            mode: model.settings.notificationMode, now: now,
            zoneNames: Dictionary(uniqueKeysWithValues: (store.washBins + store.dryTypes).map { ($0.id, $0.name) }),
            dryMethods: Dictionary(uniqueKeysWithValues: store.dryTypes.compactMap { z in z.drySettings.map { (z.id, $0.method) } }),
            load: store.meta.load,
            dressed: Set(store.feedOwners.filter { store.wearing($0, now: now) != nil })
        ))
    }

    private func apply(_ plan: [PlannedNotification]) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter(Self.isOurs)
        let wanted = Set(plan.map(\.id))
        // Scheduled ones are replaced every time (their text follows the data).
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !wanted.contains($0) || $0.hasPrefix("pile|") || $0.hasPrefix("sug|") || $0.hasPrefix("load|") })
        var delivered = Set(UserDefaults.standard.stringArray(forKey: deliveredKey) ?? [])
        for item in plan {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.categoryIdentifier = item.category
            content.userInfo = item.userInfo
            content.sound = .default
            content.threadIdentifier = item.kind.rawValue
            let trigger: UNNotificationTrigger?
            if let date = item.fireDate {
                // A load's moment: once, at that time.
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            } else if let at = item.at {
                trigger = UNCalendarNotificationTrigger(dateMatching: at, repeats: false)
            } else {
                // "Now" notifications are shown once per question / item.
                guard !delivered.contains(item.id) else { continue }
                delivered.insert(item.id)
                trigger = nil
            }
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
        UserDefaults.standard.set(Array(delivered.suffix(300)), forKey: deliveredKey)
    }

    static func isOurs(_ id: String) -> Bool { prefixes.contains { id.hasPrefix($0) } }

    /// Remove everything (sign-out).
    func clear() {
        Task {
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter(Self.isOurs)
            center.removePendingNotificationRequests(withIdentifiers: pending)
            let shown = await center.deliveredNotifications().map(\.request.identifier).filter(Self.isOurs)
            center.removeDeliveredNotifications(withIdentifiers: shown)
            UserDefaults.standard.removeObject(forKey: deliveredKey)
        }
    }

    // MARK: Actions

    /// A button on one of our notifications, or a tap on it.
    func handle(action: String, userInfo: [AnyHashable: Any]) async {
        guard let model else { return }
        if model.phase == .launching { await model.launch() }
        let info = userInfo.reduce(into: [String: String]()) { out, pair in
            if let key = pair.key as? String, let value = pair.value as? String { out[key] = value }
        }
        let garmentID = info["garment_id"] ?? ""
        let name = model.store.garment(garmentID)?.name ?? "that garment"
        diag("notifications", "action \(action)")
        switch action {
        case let a where a.hasPrefix("fit.") && a.count <= 6 && Int(a.dropFirst(4)) != nil:
            model.perform(.fitAnswer(garmentID, tightness: Int(a.dropFirst(4))), label: "your fit answer for \(name)")
        case "fit.yes", "fit.no":
            model.perform(.fitAnswer(garmentID, stillFits: action == "fit.yes"), label: "your fit answer for \(name)")
        case "fit.skip":
            model.perform(.fitSkip(garmentID), label: "skipping the fit question")
        case "fit.pause":
            model.perform(.fitPause(owner: info["owner"].flatMap { $0.isEmpty ? nil : $0 }), label: "pausing fit questions")
        case "pile.closet", "pile.laundry":
            model.perform(.pileAction(garmentID, action == "pile.closet" ? "closet" : "laundry"), label: "moving \(name)")
        case "sug.wear", "sug.skip":
            model.perform(.suggestRespond(owner: info["owner"], outfit: info["outfit_id"] ?? "",
                                          response: action == "sug.wear" ? "wear" : "skip"), label: "your answer to today's outfit")
        case "tryon.returned", "tryon.refunded":
            model.perform(.tryonUpdate(info["tryon_id"] ?? "", outcome: action == "tryon.returned" ? "returned" : "refunded"),
                          label: "updating a return")
        case "care.yes":
            model.perform(.careConfirm(garmentID), label: "care for \(name)")
        case "care.change":
            open(info)
            return
        case "load.wash", "load.done":
            // Loads need the server: wait for the connection the launch started.
            let deadline = Date().addingTimeInterval(8)
            while model.engine?.isConnected != true, Date() < deadline { try? await Task.sleep(for: .milliseconds(300)) }
            await model.loadDone(action == "load.wash" ? "wash" : "all")
            return
        case UNNotificationDefaultActionIdentifier:
            open(info)
            return
        default:
            return
        }
        // Launched in the background for a button: give the write a moment to go out.
        await model.engine?.flushOutbox()
        let deadline = Date().addingTimeInterval(8)
        while model.store.outboxCount > 0, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(300))
            await model.engine?.flushOutbox()
        }
    }

    private func open(_ info: [String: String]) {
        guard let model else { return }
        if info["open"] == "today" || info["outfit_id"] != nil {
            model.router.tab = .home
            model.router.homePath = .init()
            model.router.requestToday = true
        } else if let id = info["garment_id"], model.store.garment(id) != nil {
            model.router.openGarment(id)
        } else if info["tryon_id"] != nil {
            model.router.openTryons()
        } else {
            model.router.tab = .home
        }
    }
}

/// The notification centre's delegate (callbacks arrive off the main actor).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let box = UncheckedInfo(value: info)
        await AppModel.shared.notifications.handle(action: action, userInfo: box.value)
    }
}

/// `userInfo` holds only strings we put there.
struct UncheckedInfo: @unchecked Sendable { let value: [AnyHashable: Any] }
