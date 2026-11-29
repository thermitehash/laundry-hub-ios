import Foundation

/// Values that differ per signing team, read from Info.plist (set in Config/Base.xcconfig).
enum SharedConfig {
    static var appGroup: String? { Bundle.main.object(forInfoDictionaryKey: "LHAppGroup") as? String }
    static var keychainGroup: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LHKeychainGroup") as? String,
              !value.hasPrefix("$(") else { return nil }
        return value
    }
    static var defaults: UserDefaults { appGroup.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    static let scanRequestKey = "scanRequestedAt"
    /// Product links from the Share extension that it couldn't finish (offline, signed out).
    static let sharedLinksKey = "sharedProductLinks"
    static let scanRequested = Notification.Name("LaundryHubScanRequested")
}
