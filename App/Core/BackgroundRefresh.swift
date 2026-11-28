import BackgroundTasks
import Foundation
import HAClient

/// BGAppRefreshTask: run `changes` now and then so widgets stay fresh. There's
/// no push backend; alerts come from Home Assistant's own notifications.
///
/// The 1.0 crash: the launch handler was a closure formed inside the
/// main-actor `App.init`, so Swift 6 treated it as main-actor code. iOS runs
/// it on a background queue, the runtime isolation check failed and the app
/// trapped (`dispatch_assert_queue_fail` in `closure #1 in LaundryHubApp.init()`),
/// typically when the phone woke up. Everything here is nonisolated and hops
/// to the main actor explicitly.
enum BackgroundRefresh {
    nonisolated static var identifier: String {
        (Bundle.main.bundleIdentifier ?? "com.thermitehash.laundryhub") + ".refresh"
    }

    /// Call once at launch, before the app finishes launching.
    nonisolated static func register() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            handle(task)
        }
        diag("background", registered ? "refresh task registered" : "refresh task NOT registered", level: registered ? .info : .error)
    }

    nonisolated private static func handle(_ task: BGTask) {
        diag("background", "refresh task launched")
        let completion = TaskCompletion(task)
        let work = Task { @MainActor in
            let ok = await run()
            completion.finish(success: ok)
        }
        // Expiration: stop and report immediately. `finish` runs at most once.
        task.expirationHandler = {
            diag("background", "refresh task expired", level: .warning)
            work.cancel()
            completion.finish(success: false)
        }
    }

    nonisolated static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            diag("background", "schedule failed: \(error.localizedDescription)", level: .warning)
        }
    }

    @MainActor
    static func run() async -> Bool {
        schedule()
        let model = AppModel.shared
        await model.launch()  // a background launch may arrive before any UI
        guard let engine = model.engine, !Task.isCancelled else { return true }
        return await engine.backgroundRefresh()
    }
}

/// Completes a BGTask exactly once, from whichever side gets there first.
private final class TaskCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let task: BGTask

    init(_ task: BGTask) { self.task = task }

    func finish(success: Bool) {
        let first = lock.withLock { () -> Bool in
            guard !done else { return false }
            done = true
            return true
        }
        guard first else { return }
        task.setTaskCompleted(success: success)
        diag("background", "refresh task completed: \(success)")
    }
}
