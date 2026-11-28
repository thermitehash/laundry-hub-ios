import SwiftUI

@main
struct LaundryHubApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Nonisolated registration: see BackgroundRefresh (the 1.0 wake crash).
        BackgroundRefresh.register()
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
            switch phase {
            case .active: model.didBecomeActive()
            case .background: model.didEnterBackground()
            default: break
            }
        }
    }
}
