import AppIntents
import Foundation

/// "Scan Laundry Tag": opens the app straight into an iPhone tag read. Lives in
/// both the app and the widget extension so the Control Center control, the
/// Action button, Siri, Shortcuts and Spotlight can all start it.
struct ScanLaundryTagIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Laundry Tag"
    static let description = IntentDescription("Read a garment's tag with your iPhone, like a closet reader.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        // Runs in the app (openAppWhenRun). The app starts the NFC session when
        // it sees the request, also if it was launched cold by the intent.
        SharedConfig.defaults.set(Date(), forKey: SharedConfig.scanRequestKey)
        NotificationCenter.default.post(name: SharedConfig.scanRequested, object: nil)
        return .result()
    }
}
