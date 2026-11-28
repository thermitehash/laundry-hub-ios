import BackgroundTasks
import SwiftUI

@main
struct LaundryHubApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: BackgroundRefresh.identifier, using: nil) { task in
            let work = Task { @MainActor in
                await BackgroundRefresh.run()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Hub.accent)
                .task { await model.launch() }
                .onOpenURL { model.router.handle($0, scanner: model.scanner) }
                .onReceive(NotificationCenter.default.publisher(for: SharedConfig.scanRequested)) { _ in
                    model.scanner.checkPendingRequest()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.scanner.checkPendingRequest()
            Task { await model.engine?.refresh() }
        }
    }
}
