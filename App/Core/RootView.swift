import LaundryAPI
import Store
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .launching:
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity).background(Hub.surface)
        case .signedOut:
            SignInView()
        case .signedIn:
            if let verdict = model.engine?.compatibility, !verdict.isCompatible {
                UpdateNeededView(verdict: verdict)
            } else {
                MainTabs()
            }
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var router = model.router
        @Bindable var scanner = model.scanner
        let routerRef = model.router
        let scannerRef = model.scanner
        // The centre slot starts a scan and Add opens its sheet, instead of selecting a tab.
        let selection = Binding<AppTab>(
            get: { routerRef.tab },
            set: { tab in
                switch tab {
                case .scan: scannerRef.start()
                case .add: routerRef.add(uid: nil)
                default: routerRef.tab = tab
                }
            }
        )
        TabView(selection: selection) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                NavigationStack(path: $router.homePath) { HomeView().garmentDestinations() }
            }
            Tab(value: AppTab.closet) {
                NavigationStack(path: $router.closetPath) { ClosetView().garmentDestinations() }
            } label: {
                let count = model.store.purchasesToReview(for: model.permissions).count
                if let icon = BadgedTabIcon.image(symbol: "square.grid.2x2.fill", count: count, selected: router.tab == .closet,
                                                  scheme: colorScheme) {
                    Label { Text("Closet") } icon: { Image(uiImage: icon).renderingMode(.original) }
                        .accessibilityValue(count > 0 ? "\(count) purchases to review" : "")
                } else {
                    Label("Closet", systemImage: "square.grid.2x2")
                }
            }
            // Under the raised Scan button; same layout for every role.
            Tab(value: AppTab.scan) {
                Color.clear
            } label: {
                Label("Scan", systemImage: "wave.3.right")
            }
            Tab("Add", systemImage: "plus.circle", value: AppTab.add) {
                Color.clear
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack(path: $router.settingsPath) { SettingsView().garmentDestinations() }
            }
        }
        .scanButton(reserveSpace: false)
        .safeAreaInset(edge: .top, spacing: 0) { BannerStack() }
        .sheet(item: Binding(get: { scannerRef.unknownTag.map(UnknownTagID.init) }, set: { scannerRef.unknownTag = $0?.uid })) { item in
            NavigationStack { UnknownTagSheet(uid: item.uid) }
                .presentationDetents([.large])
                .scanButton()
        }
        .sheet(item: $router.addRequest, onDismiss: { model.addFlowClosed() }) { request in
            NavigationStack { AddView(request: request) }
                .presentationDetents([.large])
                .scanButton()
        }
        .sheet(item: $scanner.outcome) { outcome in
            ScanResultSheet(outcome: outcome)
                .presentationDetents([.large])
                .scanButton()
        }
        .alert("iPhone scan", isPresented: Binding(get: { scanner.message != nil }, set: { if !$0 { scanner.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanner.message ?? "")
        }
    }
}

struct UnknownTagID: Identifiable { var uid: String; var id: String { uid } }

/// "Wore Navy cardigan · Undo" for 10 seconds.
struct UndoToastView: View {
    @Environment(AppModel.self) private var model
    let toast: AppModel.UndoToast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Hub.ok)
            Text(toast.message).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("toast-message")
            if let label = toast.actionLabel {
                Button(label) { model.undoLast() }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier(label == "Undo" ? "undo" : "toast-action")
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
        .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(Hub.border))
        .padding(.horizontal, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("undo-toast")
    }
}

extension TapOutcome: @retroactive Identifiable {
    public var id: String { uid }
}

extension View {
    func garmentDestinations() -> some View {
        navigationDestination(for: GarmentRoute.self) { GarmentDetailView(garmentID: $0.id) }
            .navigationDestination(for: PurchasesRoute.self) { _ in PurchasesView() }
            // v0.3.7 / v0.3.8
            .navigationDestination(for: WashBinRoute.self) { WashBinView(bin: $0.bin) }
            .navigationDestination(for: CareConfirmRoute.self) { _ in CareConfirmView() }
            .navigationDestination(for: ZoneSettingsRoute.self) { ZoneSettingsView(zoneID: $0.zone) }
            .navigationDestination(for: WasherRoute.self) { _ in WasherSettingsView() }
            .navigationDestination(for: DayScheduleRoute.self) { DayScheduleView(owner: $0.owner) }
    }
}

/// Non-blocking banners: conflicts (Re-apply / Dismiss), expired taps, errors.
struct BannerStack: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            if model.engine?.isConnected == false, model.phase == .signedIn {
                OfflineBar()
            }
            if let toast = model.undoToast { UndoToastView(toast: toast) }
            ForEach(model.store.banners.suffix(3)) { banner in
                BannerView(banner: banner)
            }
        }
        .animation(.default, value: model.store.banners)
    }
}

struct OfflineBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
            Text(model.store.outboxCount > 0
                 ? "Offline · \(model.store.outboxCount) change\(model.store.outboxCount == 1 ? "" : "s") waiting"
                 : "Offline · showing saved data")
            Spacer()
            Button("Retry") { Task { await model.engine?.refresh() } }
                .font(.footnote.weight(.semibold))
        }
        .font(.footnote)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .foregroundStyle(Hub.warn)
        .background(Hub.warnTint)
        .accessibilityElement(children: .combine)
    }
}

struct BannerView: View {
    @Environment(AppModel.self) private var model
    let banner: Banner

    var isConflict: Bool { if case .conflict = banner.kind { true } else { false } }
    var symbol: String {
        switch banner.kind {
        case .conflict: "arrow.triangle.2.circlepath"
        case .expiredTaps: "clock.badge.exclamationmark"
        case .error: "exclamationmark.triangle"
        case .info: "info.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(isConflict ? Hub.accent : Hub.warn)
                Text(banner.message).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                if !isConflict {
                    Button { model.store.dismissBanner(banner.id) } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold))
                    }
                    .accessibilityLabel("Dismiss")
                    .frame(minWidth: Hub.touch, minHeight: 24)
                }
            }
            if isConflict {
                HStack {
                    Button("Re-apply") { model.engine?.reapply(banner) }.buttonStyle(.borderedProminent)
                    Button("Dismiss") { model.store.dismissBanner(banner.id) }.buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
        .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(Hub.border))
        .padding(.horizontal, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}
