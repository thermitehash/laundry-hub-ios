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
            MainTabs()
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var router = model.router
        @Bindable var scanner = model.scanner
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                NavigationStack(path: $router.homePath) { HomeView().garmentDestinations() }
            }
            Tab("Closet", systemImage: "square.grid.2x2", value: AppTab.closet) {
                NavigationStack(path: $router.closetPath) { ClosetView().garmentDestinations() }
            }
            if model.permissions.canCreateGarments {
                Tab("Add", systemImage: "plus.circle", value: AppTab.add) {
                    NavigationStack { AddView() }
                }
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack(path: $router.settingsPath) { SettingsView().garmentDestinations() }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { BannerStack() }
        .sheet(item: $scanner.outcome) { outcome in
            ScanResultSheet(outcome: outcome)
                .presentationDetents([.medium, .large])
        }
        .alert("iPhone scan", isPresented: Binding(get: { scanner.message != nil }, set: { if !$0 { scanner.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanner.message ?? "")
        }
    }
}

extension TapOutcome: @retroactive Identifiable {
    public var id: String { uid }
}

extension View {
    func garmentDestinations() -> some View {
        navigationDestination(for: GarmentRoute.self) { GarmentDetailView(garmentID: $0.id) }
            .navigationDestination(for: PurchasesRoute.self) { _ in PurchasesView() }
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
