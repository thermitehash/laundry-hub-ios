import BackgroundTasks
import Foundation

/// BGAppRefreshTask: run `changes` now and then so widgets stay fresh. There's
/// no push backend; alerts come from Home Assistant's own notifications.
enum BackgroundRefresh {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "com.thermitehash.laundryhub") + ".refresh" }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor
    static func run() async {
        schedule()
        guard let engine = AppModel.shared.engine else { return }
        _ = await engine.backgroundRefresh()
    }
}
