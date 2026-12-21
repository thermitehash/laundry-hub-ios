import Foundation
import Observation
import Store

/// Phone-only preferences (kept in the App Group so intents see them).
@MainActor
@Observable
final class AppSettings {
    /// Shown in recent taps as `phone:<name>`.
    var deviceName: String {
        didSet { defaults.set(deviceName, forKey: "deviceName"); AppModel.shared.engine?.deviceName = deviceName }
    }

    /// Skip the sheet after an iPhone tap: "" (ask), "put_away:closet_1",
    /// "put_away:closet_2", "in_wash" (garment's bin), "drying" (its dry type).
    var defaultTapAction: String { didSet { defaults.set(defaultTapAction, forKey: "defaultTapAction") } }

    /// Keep reading after each tag (sorting a basket).
    var continuousScan: Bool { didSet { defaults.set(continuousScan, forKey: "continuousScan") } }

    /// Purchases-to-review count on the app icon (off by default; asks for badge permission).
    var iconBadge: Bool {
        didSet {
            defaults.set(iconBadge, forKey: "iconBadge")
            AppModel.shared.updateIconBadge(requestPermission: iconBadge)
        }
    }

    /// v0.3 notifications from this phone (fit, pile reminder, today's outfit, returns).
    /// Automatic: only for people Home Assistant doesn't already notify.
    var notificationMode: NotificationMode {
        didSet {
            defaults.set(notificationMode.rawValue, forKey: "notificationMode")
            AppModel.shared.notifications.replan(requestPermission: notificationMode != .off)
        }
    }

    @ObservationIgnored private let defaults = SharedConfig.defaults

    init() {
        deviceName = defaults.string(forKey: "deviceName") ?? "iPhone"
        defaultTapAction = defaults.string(forKey: "defaultTapAction") ?? ""
        continuousScan = defaults.bool(forKey: "continuousScan")
        iconBadge = defaults.bool(forKey: "iconBadge")
        notificationMode = defaults.string(forKey: "notificationMode").flatMap(NotificationMode.init) ?? .automatic
    }

    /// v0.3.19: one "Put away in …" per closet the server has. A saved closet that
    /// was deleted stays listed (the tap then asks, since no action matches it).
    static func tapActionChoices(closets: [Zone], current: String) -> [(id: String, label: String)] {
        var choices: [(id: String, label: String)] = [("", "Ask each time")]
        choices += closets.map { ("put_away:\($0.id)", "Put away in \($0.name)") }
        if current.hasPrefix("put_away:"), !choices.contains(where: { $0.id == current }) {
            choices.append((current, "Put away in \(Station.closetName(String(current.dropFirst(9))))"))
        }
        choices += [("in_wash", "Into its wash bin"), ("drying", "Drying (its dry type)")]
        return choices
    }
}
